#pragma once
// =====================================================================
// Factory-only 8-LED WS2812 visual test (USB UART0, unclaimed only)
// =====================================================================
// Strictly unreachable in normal use:
//   - NO HTTP / LAN / Wi-Fi / app / native-API endpoint exists.
//   - Accepted ONLY on physical USB serial (UART0).
//   - Refused permanently once ANY phone is paired (`has_any_phone()`).
//   - Requires the exact 6-hex-char board ID: `RYVO_FACTORY_LED_TEST <id6>`
//   - Refused if ANY relay is currently ON; NEVER switches any relay.
//   - Cycles all 8 LEDs: Red (1.5 s) -> Green (1.5 s) -> Blue (1.5 s) -> Off.
// =====================================================================

#if defined(USE_ESP32) && defined(RYVO_PAIRED_ONLY)

#include <cstdint>
#include <cstring>
#include <string>

#include <driver/uart.h>

#include "esphome/components/light/addressable_light.h"
#include "esphome/components/light/light_state.h"
#include "esphome/components/switch/switch.h"
#include "esphome/core/hal.h"
#include "esphome/core/log.h"

#include "ryvo_pairing.h"

namespace ryvo_factory_led {

static const char *const TAG = "ryvo_factory_led";
static constexpr uint32_t PHASE_MS = 1500u;
static constexpr uint8_t TEST_LEVEL = 128;  // ~50% brightness for safe USB power draw

class FactoryLedTester {
 public:
  void tick(esphome::light::LightState *strip, esphome::switch_::Switch *const relays[8],
            bool &active_flag, bool &dirty_flag) {
    this->poll_uart_(relays, active_flag, dirty_flag);

    if (this->step_ == 0 || strip == nullptr) return;

    // Abort immediately if a phone gets paired or any relay turns ON mid-test.
    if (ryvo_pairing::instance().has_any_phone() || any_relay_on_(relays)) {
      this->paint_all_(strip, 0, 0, 0);
      this->step_ = 0;
      active_flag = false;
      dirty_flag = true;
      ESP_LOGW(TAG, "FACTORY_LED_TEST ABORTED");
      return;
    }

    const uint32_t now = esphome::millis();
    if (static_cast<int32_t>(now - this->step_deadline_ms_) < 0) return;

    this->step_++;
    if (this->step_ == 2) {
      this->paint_all_(strip, 0, TEST_LEVEL, 0);
      this->step_deadline_ms_ = now + PHASE_MS;
      ESP_LOGI(TAG, "FACTORY_LED_TEST COLOR=GREEN");
    } else if (this->step_ == 3) {
      this->paint_all_(strip, 0, 0, TEST_LEVEL);
      this->step_deadline_ms_ = now + PHASE_MS;
      ESP_LOGI(TAG, "FACTORY_LED_TEST COLOR=BLUE");
    } else {
      this->paint_all_(strip, 0, 0, 0);
      this->step_ = 0;
      active_flag = false;
      dirty_flag = true;
      ESP_LOGI(TAG, "FACTORY_LED_TEST DONE");
    }
  }

 private:
  static bool any_relay_on_(esphome::switch_::Switch *const relays[8]) {
    for (int i = 0; i < 8; i++) {
      if (relays[i] != nullptr && relays[i]->state) return true;
    }
    return false;
  }

  static void paint_all_(esphome::light::LightState *strip, uint8_t r, uint8_t g, uint8_t b) {
    auto *out = static_cast<esphome::light::AddressableLight *>(strip->get_output());
    if (out == nullptr || out->size() < 8) return;
    for (int i = 0; i < 8; i++) {
      (*out)[i] = esphome::Color(r, g, b, 0);
    }
    out->schedule_show();
  }

  void poll_uart_(esphome::switch_::Switch *const relays[8], bool &active_flag, bool &dirty_flag) {
    uint8_t buf[64];
    const int n = uart_read_bytes(UART_NUM_0, buf, sizeof(buf), 0);
    if (n <= 0) return;
    for (int i = 0; i < n; i++) {
      const char ch = static_cast<char>(buf[i]);
      if (ch == '\r' || ch == '\n') {
        if (!this->rx_line_.empty()) {
          this->handle_line_(this->rx_line_, relays, active_flag, dirty_flag);
          this->rx_line_.clear();
        }
      } else if (this->rx_line_.size() < 64 && ch >= 0x20 && ch <= 0x7E) {
        this->rx_line_.push_back(ch);
      } else if (this->rx_line_.size() >= 64) {
        this->rx_line_.clear();
      }
    }
  }

  void handle_line_(const std::string &line, esphome::switch_::Switch *const relays[8],
                    bool &active_flag, bool &dirty_flag) {
    static const char kPrefix[] = "RYVO_FACTORY_LED_TEST ";
    if (line.rfind(kPrefix, 0) != 0) return;

    // Never reachable once any phone is paired (normal use).
    if (ryvo_pairing::instance().has_any_phone()) {
      ESP_LOGW(TAG, "FACTORY_LED_TEST REJECTED_PAIRED");
      return;
    }

    const std::string req_id = line.substr(sizeof(kPrefix) - 1);
    const std::string actual_id6 = ryvo_pairing::instance().board_id_hex().substr(0, 6);
    if (req_id != actual_id6) {
      ESP_LOGW(TAG, "FACTORY_LED_TEST REJECTED_ID");
      return;
    }

    if (any_relay_on_(relays)) {
      ESP_LOGW(TAG, "FACTORY_LED_TEST REJECTED_RELAY_ON");
      return;
    }

    if (this->step_ != 0) return;
    active_flag = true;
    dirty_flag = false;
    this->step_ = 1;
    this->step_deadline_ms_ = esphome::millis() + PHASE_MS;
    this->pending_red_ = true;
    ESP_LOGI(TAG, "FACTORY_LED_TEST COLOR=RED");
  }

 public:
  void paint_pending_red(esphome::light::LightState *strip) {
    if (!this->pending_red_ || strip == nullptr) return;
    this->pending_red_ = false;
    this->paint_all_(strip, TEST_LEVEL, 0, 0);
  }

 private:
  uint8_t step_{0};
  bool pending_red_{false};
  uint32_t step_deadline_ms_{0};
  std::string rx_line_;
};

inline FactoryLedTester &instance() {
  static FactoryLedTester inst;
  return inst;
}

}  // namespace ryvo_factory_led

#endif  // USE_ESP32 && RYVO_PAIRED_ONLY
