#pragma once
// =====================================================================
// Ryvo public first-time setup security (ESP32, ESP-IDF)
// =====================================================================
// Enabled ONLY when RYVO_PUBLIC_SETUP is defined (e.g. ryvo-room1-public.yaml).
// Guarantees for a secrets-free firmware build:
//   1. Unique random per-board WPA2-PSK SoftAP password stored in fixed-hash
//      NVS ("RYAP" + CRC32). NEVER falls back to an open AP or shared default.
//   2. Per-owner HTTP Basic Auth stored in fixed-hash NVS ("RYOL" + CRC32).
//      While unclaimed, web_server credentials are locked at boot (priority 600)
//      to a random RAM-only token so no compile-time placeholder can log in.
//   3. Atomic claim staged in RAM during Wi-Fi verification: wrong Wi-Fi
//      password wipes candidate Wi-Fi AND owner login, leaving NVS untouched
//      so the user can retry on the hotspot. Commit happens ONLY after Wi-Fi
//      verifies with a valid IPv4.
//   4. Owner claim requests are accepted ONLY from a SoftAP peer (192.168.4.x)
//      while the captive portal is active and the board is unclaimed.
//   5. Passwords are NEVER returned over HTTP, mDNS, or logs after claim.
// =====================================================================

#if defined(USE_ESP32) && defined(RYVO_PUBLIC_SETUP)

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>

#include <esp_random.h>
#include <esp_http_server.h>
#include <lwip/sockets.h>

#include "esphome/components/web_server_base/web_server_base.h"
#include "esphome/components/wifi/wifi_component.h"
#include "esphome/core/application.h"
#include "esphome/core/helpers.h"
#include "esphome/core/log.h"
#include "esphome/core/preferences.h"

namespace ryvo_setup {

static const char *const TAG = "ryvo_setup";
static constexpr uint32_t AP_PREF_HASH = 0x52594150u;     // "RYAP"
static constexpr uint32_t AP_MAGIC = 0x52594150u;
static constexpr uint32_t OWNER_PREF_HASH = 0x52594F4Cu;  // "RYOL"
static constexpr uint32_t OWNER_MAGIC = 0x52594F4Cu;
static constexpr uint16_t RECORD_VERSION = 1;

static inline void wipe_secret(void *ptr, size_t len) {
  volatile uint8_t *p = static_cast<volatile uint8_t *>(ptr);
  while (len-- > 0) *p++ = 0;
}

static inline uint32_t crc32_calc(const uint8_t *data, size_t len) {
  uint32_t crc = 0xFFFFFFFFu;
  for (size_t i = 0; i < len; i++) {
    crc ^= data[i];
    for (int b = 0; b < 8; b++) {
      const uint32_t mask = -(crc & 1u);
      crc = (crc >> 1) ^ (0xEDB88320u & mask);
    }
  }
  return ~crc;
}

static inline bool has_bad_chars(const std::string &s, bool forbid_colon) {
  for (unsigned char ch : s) {
    if (ch < 0x20 || ch == 0x7F) return true;
    if (forbid_colon && ch == ':') return true;
  }
  return false;
}

static inline std::string random_token(size_t len, const char *alphabet, size_t alpha_len) {
  std::string out;
  out.resize(len);
  for (size_t i = 0; i < len; i++) {
    const uint32_t r = esp_random();
    out[i] = alphabet[r % alpha_len];
  }
  return out;
}

static inline void append_escaped(std::string &out, const std::string &s) {
  for (unsigned char c : s) {
    switch (c) {
      case '"': out.append("\\\""); break;
      case '\\': out.append("\\\\"); break;
      case '\b': out.append("\\b"); break;
      case '\f': out.append("\\f"); break;
      case '\n': out.append("\\n"); break;
      case '\r': out.append("\\r"); break;
      case '\t': out.append("\\t"); break;
      default:
        if (c < 0x20) {
          char buf[8];
          snprintf(buf, sizeof(buf), "\\u%04x", c);
          out.append(buf);
        } else {
          out.push_back(static_cast<char>(c));
        }
    }
  }
}

struct SavedApRecord {
  uint32_t magic;
  uint16_t version;
  uint16_t reserved;
  char password[17];  // 16 chars + NUL
  uint8_t pad[3];
  uint32_t crc32;
};

struct SavedOwnerRecord {
  uint32_t magic;
  uint16_t version;
  uint16_t reserved;
  char username[33];
  char password[65];
  uint8_t pad[2];
  uint32_t crc32;
};

class SecurityState {
 public:
  void apply_boot_security() {
    if (this->boot_applied_) return;
    this->boot_applied_ = true;

    this->ap_pref_ = esphome::global_preferences->make_preference<SavedApRecord>(AP_PREF_HASH, true);
    this->owner_pref_ = esphome::global_preferences->make_preference<SavedOwnerRecord>(OWNER_PREF_HASH, true);

    // 1) Load or generate unique random per-board WPA2-PSK hotspot password.
    SavedApRecord ap_rec{};
    bool ap_valid = false;
    if (this->ap_pref_.load(&ap_rec) && ap_rec.magic == AP_MAGIC && ap_rec.version == RECORD_VERSION) {
      ap_rec.password[sizeof(ap_rec.password) - 1] = '\0';
      const uint32_t expect = crc32_calc(reinterpret_cast<const uint8_t *>(&ap_rec), offsetof(SavedApRecord, crc32));
      const size_t plen = strlen(ap_rec.password);
      if (expect == ap_rec.crc32 && plen >= 12 && plen <= 16) {
        ap_valid = true;
      }
    }

    std::string ap_pass;
    if (ap_valid) {
      ap_pass = ap_rec.password;
    } else {
      static const char kAlpha[] = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789";
      ap_pass = random_token(16, kAlpha, sizeof(kAlpha) - 1);
      wipe_secret(&ap_rec, sizeof(ap_rec));
      ap_rec.magic = AP_MAGIC;
      ap_rec.version = RECORD_VERSION;
      strncpy(ap_rec.password, ap_pass.c_str(), sizeof(ap_rec.password) - 1);
      ap_rec.crc32 = crc32_calc(reinterpret_cast<const uint8_t *>(&ap_rec), offsetof(SavedApRecord, crc32));
      if (this->ap_pref_.save(&ap_rec)) {
        esphome::global_preferences->sync();
        ESP_LOGI(TAG, "Generated unique per-board setup hotspot password");
      } else {
        ESP_LOGW(TAG, "Could not persist AP password; using random RAM-only WPA2 password");
      }
    }
    wipe_secret(&ap_rec, sizeof(ap_rec));

    if (esphome::wifi::global_wifi_component != nullptr && esphome::wifi::global_wifi_component->has_ap()) {
      auto ap = esphome::wifi::global_wifi_component->get_ap();
      ap.set_password(ap_pass);
      esphome::wifi::global_wifi_component->set_ap(ap);
    }

    // 2) Load claimed owner login OR lock web_server to an unguessable random RAM token.
    SavedOwnerRecord ow_rec{};
    bool owner_valid = false;
    if (this->owner_pref_.load(&ow_rec) && ow_rec.magic == OWNER_MAGIC && ow_rec.version == RECORD_VERSION) {
      ow_rec.username[sizeof(ow_rec.username) - 1] = '\0';
      ow_rec.password[sizeof(ow_rec.password) - 1] = '\0';
      const uint32_t expect = crc32_calc(reinterpret_cast<const uint8_t *>(&ow_rec), offsetof(SavedOwnerRecord, crc32));
      if (expect == ow_rec.crc32 && ow_rec.username[0] != '\0' && strlen(ow_rec.password) >= 8) {
        owner_valid = true;
      }
    }

    if (owner_valid) {
      {
        std::lock_guard<std::mutex> lock(this->mu_);
        this->claimed_ = true;
      }
      if (esphome::web_server_base::global_web_server_base != nullptr) {
        esphome::web_server_base::global_web_server_base->set_auth_username(ow_rec.username);
        esphome::web_server_base::global_web_server_base->set_auth_password(ow_rec.password);
      }
      ESP_LOGI(TAG, "Owner login applied from NVS");
    } else {
      {
        std::lock_guard<std::mutex> lock(this->mu_);
        this->claimed_ = false;
      }
      static const char kHex[] = "0123456789abcdef";
      std::string lock_pw = random_token(32, kHex, sizeof(kHex) - 1);
      if (esphome::web_server_base::global_web_server_base != nullptr) {
        esphome::web_server_base::global_web_server_base->set_auth_username("__ryvo_unclaimed__");
        esphome::web_server_base::global_web_server_base->set_auth_password(lock_pw);
      }
      wipe_secret(lock_pw.data(), lock_pw.size());
      const std::string ap_ssid =
          (esphome::wifi::global_wifi_component != nullptr && esphome::wifi::global_wifi_component->has_ap())
              ? esphome::wifi::global_wifi_component->get_ap().get_ssid().str()
              : (esphome::App.get_name() + "-fallback");
      // Printed ONLY over USB serial while unclaimed so a sticker/QR or setup flow can obtain it.
      ESP_LOGI(TAG, "UNCLAIMED SETUP HOTSPOT SSID=%s PASSWORD=%s", ap_ssid.c_str(), ap_pass.c_str());
    }

    wipe_secret(&ow_rec, sizeof(ow_rec));
    wipe_secret(ap_pass.data(), ap_pass.size());
  }

  bool is_claimed() {
    std::lock_guard<std::mutex> lock(this->mu_);
    return this->claimed_;
  }

  bool stage_owner(const std::string &user, const std::string &pass, std::string &err_code) {
    if (user.empty() || user.size() > 32 || has_bad_chars(user, true)) {
      err_code = "invalid_owner_username";
      return false;
    }
    if (pass.size() < 8 || pass.size() > 64 || has_bad_chars(pass, false)) {
      err_code = "invalid_owner_password";
      return false;
    }
    std::lock_guard<std::mutex> lock(this->mu_);
    if (this->claimed_) {
      err_code = "already_claimed";
      return false;
    }
    wipe_secret(&this->pending_, sizeof(this->pending_));
    memcpy(this->pending_.username, user.data(), user.size());
    memcpy(this->pending_.password, pass.data(), pass.size());
    this->has_pending_ = true;
    return true;
  }

  void clear_pending_owner() {
    std::lock_guard<std::mutex> lock(this->mu_);
    wipe_secret(&this->pending_, sizeof(this->pending_));
    this->has_pending_ = false;
  }

  bool commit_pending_owner() {
    SavedOwnerRecord copy{};
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      if (!this->has_pending_) return true;
      copy = this->pending_;
      wipe_secret(&this->pending_, sizeof(this->pending_));
      this->has_pending_ = false;
    }

    copy.magic = OWNER_MAGIC;
    copy.version = RECORD_VERSION;
    copy.reserved = 0;
    copy.username[sizeof(copy.username) - 1] = '\0';
    copy.password[sizeof(copy.password) - 1] = '\0';
    copy.crc32 = crc32_calc(reinterpret_cast<const uint8_t *>(&copy), offsetof(SavedOwnerRecord, crc32));

    const bool saved = this->owner_pref_.save(&copy);
    esphome::global_preferences->sync();
    if (!saved) {
      wipe_secret(&copy, sizeof(copy));
      ESP_LOGE(TAG, "Failed to persist claimed owner login");
      return false;
    }

    if (esphome::web_server_base::global_web_server_base != nullptr) {
      esphome::web_server_base::global_web_server_base->set_auth_username(copy.username);
      esphome::web_server_base::global_web_server_base->set_auth_password(copy.password);
    }
    wipe_secret(&copy, sizeof(copy));

    {
      std::lock_guard<std::mutex> lock(this->mu_);
      this->claimed_ = true;
    }
    ESP_LOGI(TAG, "Owner login committed to NVS and applied");
    return true;
  }

  void append_status_fields(std::string &out) {
    bool claimed;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      claimed = this->claimed_;
    }
    char mac_buf[18] = "";
    esphome::get_mac_address_pretty_into_buffer(mac_buf);

    out.append(",\"setup_capable\":true,\"claimed\":");
    out.append(claimed ? "true" : "false");
    out.append(",\"friendly_name\":\"");
    append_escaped(out, esphome::App.get_friendly_name());
    out.append("\",\"mac\":\"");
    append_escaped(out, std::string(mac_buf));
    out.push_back('"');
#ifdef ESPHOME_PROJECT_NAME
    out.append(",\"project_name\":\"");
    append_escaped(out, std::string(ESPHOME_PROJECT_NAME));
    out.push_back('"');
#endif
#ifdef ESPHOME_PROJECT_VERSION
    out.append(",\"project_version\":\"");
    append_escaped(out, std::string(ESPHOME_PROJECT_VERSION));
    out.push_back('"');
#endif
  }

  static bool is_softap_client(httpd_req_t *req) {
    if (req == nullptr) return false;
    const int fd = httpd_req_to_sockfd(req);
    if (fd < 0) return false;
    struct sockaddr_storage addr{};
    socklen_t len = sizeof(addr);
    if (getpeername(fd, reinterpret_cast<struct sockaddr *>(&addr), &len) != 0) {
      return false;
    }
    uint32_t ip_be = 0;
    if (addr.ss_family == AF_INET) {
      ip_be = reinterpret_cast<const struct sockaddr_in *>(&addr)->sin_addr.s_addr;
#if defined(LWIP_IPV6) && LWIP_IPV6
    } else if (addr.ss_family == AF_INET6) {
      const auto *bytes = reinterpret_cast<const struct sockaddr_in6 *>(&addr)->sin6_addr.s6_addr;
      // Accept IPv4-mapped IPv6 addresses (::ffff:192.168.4.x).
      const bool v4_mapped = bytes[0] == 0 && bytes[1] == 0 && bytes[2] == 0 && bytes[3] == 0 &&
                             bytes[4] == 0 && bytes[5] == 0 && bytes[6] == 0 && bytes[7] == 0 &&
                             bytes[8] == 0 && bytes[9] == 0 && bytes[10] == 0xFF && bytes[11] == 0xFF;
      if (!v4_mapped) return false;
      memcpy(&ip_be, bytes + 12, 4);
#endif
    } else {
      return false;
    }
    const uint8_t *oct = reinterpret_cast<const uint8_t *>(&ip_be);
    return oct[0] == 192 && oct[1] == 168 && oct[2] == 4;
  }

 private:
  std::mutex mu_;
  bool boot_applied_{false};
  bool claimed_{false};
  bool has_pending_{false};
  SavedOwnerRecord pending_{};
  esphome::ESPPreferenceObject ap_pref_{};
  esphome::ESPPreferenceObject owner_pref_{};
};

inline SecurityState &instance() {
  static SecurityState inst;
  return inst;
}

inline void apply_boot_security() { instance().apply_boot_security(); }
inline bool is_claimed() { return instance().is_claimed(); }
inline bool stage_owner(const std::string &user, const std::string &pass, std::string &err_code) {
  return instance().stage_owner(user, pass, err_code);
}
inline void clear_pending_owner() { instance().clear_pending_owner(); }
inline bool commit_pending_owner() { return instance().commit_pending_owner(); }
inline void append_status_fields(std::string &out) { instance().append_status_fields(out); }
inline bool is_softap_client(httpd_req_t *req) { return SecurityState::is_softap_client(req); }

}  // namespace ryvo_setup

#endif  // USE_ESP32 && RYVO_PUBLIC_SETUP
