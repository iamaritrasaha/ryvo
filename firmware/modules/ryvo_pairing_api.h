#pragma once
// =====================================================================
// Ryvo paired-only HTTP/SSE/OTA API handler (/ryvo/v1/*, ESP32)
// =====================================================================
// Registered at on_boot priority 600 on WebServerBase (port 80) with NO
// web_server: control page, NO Basic Auth, and NO HTML/CSS/JS assets.
// Every path outside /ryvo/v1/* returns 404 plain text.
// =====================================================================

#if defined(USE_ESP32) && defined(RYVO_PAIRED_ONLY)

#include <cerrno>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#include <esp_ota_ops.h>
#include <esp_partition.h>
#include <esp_http_server.h>
#include <lwip/sockets.h>
#include <mbedtls/sha256.h>

#include "esphome/components/binary_sensor/binary_sensor.h"
#include "esphome/components/button/button.h"
#include "esphome/components/number/number.h"
#include "esphome/components/sensor/sensor.h"
#include "esphome/components/switch/switch.h"
#include "esphome/components/text/text.h"
#include "esphome/components/text_sensor/text_sensor.h"
#include "esphome/components/update/update_entity.h"
#include "esphome/components/web_server_base/web_server_base.h"
#include "esphome/components/web_server_idf/web_server_idf.h"
#include "esphome/core/application.h"
#include "esphome/core/hal.h"
#include "esphome/core/log.h"

#include "ryvo_pairing.h"
#include "ryvo_wifi_manager.h"

namespace ryvo_pairing_api {

static const char *const TAG = "ryvo_api";
static constexpr size_t MAX_JSON_BODY = 4096;
static constexpr size_t MAX_SSE_CLIENTS = 4;
static constexpr uint32_t SSE_HEARTBEAT_MS = 15000u;

struct EntityBindings {
  esphome::switch_::Switch *relays[8]{};
  esphome::switch_::Switch *auto_mode{nullptr};
  esphome::number::Number *fan_temp_threshold{nullptr};
  esphome::number::Number *motion_light_timeout{nullptr};
  esphome::number::Number *hidden_switches{nullptr};
  esphome::text::Text *switch_names{nullptr};
  esphome::text::Text *timer_command{nullptr};
  esphome::button::Button *timer_cancel_all{nullptr};
  esphome::text_sensor::TextSensor *active_timers{nullptr};
  esphome::text::Text *routine_slots[6]{};
  esphome::button::Button *routine_runs[6]{};
  esphome::button::Button *routine_stop{nullptr};
  esphome::button::Button *routine_queue_cancel{nullptr};
  esphome::text_sensor::TextSensor *routine_state{nullptr};
  esphome::sensor::Sensor *temp{nullptr};
  esphome::sensor::Sensor *hum{nullptr};
  esphome::sensor::Sensor *press{nullptr};
  esphome::sensor::Sensor *mq2{nullptr};
  esphome::sensor::Sensor *rssi{nullptr};
  esphome::binary_sensor::BinarySensor *motion{nullptr};
  esphome::binary_sensor::BinarySensor *bme_conn{nullptr};
  esphome::binary_sensor::BinarySensor *mcp_conn{nullptr};
  esphome::update::UpdateEntity *fw_update{nullptr};
  esphome::button::Button *check_updates{nullptr};
  esphome::sensor::Sensor *upd_progress{nullptr};
  esphome::text_sensor::TextSensor *upd_status{nullptr};
};

inline bool read_body_limited(httpd_req_t *r, size_t max_bytes, std::string &out) {
  out.clear();
  if (r->content_len == 0) return true;
  if (r->content_len > max_bytes) return false;
  out.resize(r->content_len);
  size_t got = 0;
  while (got < r->content_len) {
    const int n = httpd_req_recv(r, out.data() + got, r->content_len - got);
    if (n <= 0) {
      if (n == HTTPD_SOCK_ERR_TIMEOUT) continue;
      out.clear();
      return false;
    }
    got += static_cast<size_t>(n);
  }
  return true;
}

inline void send_plain_json(esphome::web_server_idf::AsyncWebServerRequest *req, int code, const std::string &body) {
  auto *resp = req->beginResponse(code, "application/json", body);
  resp->addHeader("Cache-Control", "no-store");
  req->send(resp);
}

inline void send_encrypted_json(esphome::web_server_idf::AsyncWebServerRequest *req,
                                const ryvo_pairing::SessionSnapshot &snap,
                                const std::string &path, uint64_t seq, int code, const std::string &plain_json) {
  std::string env;
  if (!ryvo_pairing::PairingManager::encrypt_response(snap, path, seq, code, plain_json, env)) {
    send_plain_json(req, 500, "{\"ok\":false,\"error\":\"encrypt_failed\"}");
    return;
  }
  send_plain_json(req, code, env);
}

inline bool parse_u64_header(const std::string &s, uint64_t &out) {
  if (s.empty() || s.size() > 20) return false;
  uint64_t v = 0;
  for (char c : s) {
    if (c < '0' || c > '9') return false;
    v = v * 10u + static_cast<uint64_t>(c - '0');
  }
  out = v;
  return true;
}

inline void append_num_or_null(std::string &out, esphome::sensor::Sensor *s, int decimals) {
  if (s == nullptr || !s->has_state() || std::isnan(s->state)) {
    out.append("null");
    return;
  }
  char b[32];
  snprintf(b, sizeof(b), "%.*f", decimals, s->state);
  out.append(b);
}

inline void append_bool(std::string &out, bool v) {
  out.append(v ? "true" : "false");
}

inline void append_str_field(std::string &out, const char *key, const std::string &val, bool comma = true) {
  if (comma) out.push_back(',');
  out.push_back('"');
  out.append(key);
  out.append("\":\"");
  ryvo_pairing::append_json_escaped(out, val);
  out.push_back('"');
}

inline bool send_chunk_nb(int fd, const char *data, size_t len) {
  char hdr[20];
  const int hlen = snprintf(hdr, sizeof(hdr), "%x\r\n", static_cast<unsigned>(len));
  if (hlen <= 0) return false;
  if (send(fd, hdr, static_cast<size_t>(hlen), MSG_DONTWAIT) != hlen) return false;
  if (len > 0) {
    const ssize_t n = send(fd, data, len, MSG_DONTWAIT);
    if (n != static_cast<ssize_t>(len)) return false;
  }
  if (send(fd, "\r\n", 2, MSG_DONTWAIT) != 2) return false;
  return true;
}

class ApiServer : public esphome::web_server_idf::AsyncWebHandler {
 public:
  void bind(const EntityBindings &b) {
    std::lock_guard<std::mutex> lock(this->mu_);
    this->ent_ = b;
  }

  void register_early() {
    if (this->registered_) return;
    this->registered_ = true;
    ryvo_wifi::set_callbacks(&ryvo_pairing::commit_pending_pair, &ryvo_pairing::clear_pending_pair);
    ryvo_pairing::set_reset_wipe_cb(&ryvo_wifi::clear_saved_wifi);
    ryvo_pairing::set_session_revoked_cb(&ApiServer::on_revoked_trampoline_);
    if (esphome::web_server_base::global_web_server_base != nullptr) {
      esphome::web_server_base::global_web_server_base->add_handler_without_auth(this);
      ESP_LOGI(TAG, "Paired-only /ryvo/v1/* handler registered (web control page removed)");
    }
  }

  bool canHandle(esphome::web_server_idf::AsyncWebServerRequest *) const override {
    // Handle every request on port 80 so non-/ryvo/v1/* paths always get 404 plain text.
    return true;
  }

  bool isRequestHandlerTrivial() const override { return false; }

  void handleRequest(esphome::web_server_idf::AsyncWebServerRequest *request) override {
    char url_buf[esphome::web_server_idf::AsyncWebServerRequest::URL_BUF_SIZE];
    const auto url_ref = request->url_to(url_buf);
    const std::string path(url_ref.c_str(), url_ref.size());
    const auto method = request->method();

    if (path.rfind("/ryvo/v1/", 0) != 0) {
      auto *resp = request->beginResponse(404, "text/plain",
                                          "Ryvo web control is disabled. Use the paired Ryvo Android app.");
      resp->addHeader("Cache-Control", "no-store");
      request->send(resp);
      return;
    }

    if (method == HTTP_POST && path == "/ryvo/v1/pair/start") {
      this->handle_pair_start_(request);
      return;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/pair/finish") {
      this->handle_pair_finish_(request);
      return;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/auth/hello") {
      this->handle_auth_hello_(request);
      return;
    }
    if (method == HTTP_GET && path == "/ryvo/v1/state") {
      this->handle_get_state_(request, path);
      return;
    }
    if (method == HTTP_GET && path == "/ryvo/v1/events") {
      this->handle_sse_(request, path);
      return;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/cmd") {
      this->handle_cmd_(request, path);
      return;
    }
    if (method == HTTP_GET && path == "/ryvo/v1/pair/devices") {
      this->handle_pair_devices_(request, path);
      return;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/pair/open") {
      this->handle_pair_open_(request, path);
      return;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/pair/revoke") {
      this->handle_pair_revoke_(request, path);
      return;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/update") {
      this->handle_ota_upload_(request, path);
      return;
    }

    send_plain_json(request, 404, "{\"ok\":false,\"error\":\"not_found\"}");
  }

  void tick() {
    const uint32_t now = esphome::millis();
    std::string state_json = this->build_state_json_();
    const uint32_t hash = ryvo_pairing::crc32_calc(
        reinterpret_cast<const uint8_t *>(state_json.data()), state_json.size());
    const bool changed = (hash != this->last_state_hash_);
    if (changed) this->last_state_hash_ = hash;

    std::lock_guard<std::mutex> lock(this->sse_mu_);
    for (auto *c : this->sse_clients_) {
      if (c == nullptr || c->dead) continue;
      if (!ryvo_pairing::instance().is_session_alive(c->snap.sid8, c->snap.key_id)) {
        c->dead = true;
        if (c->httpd_handle != nullptr && c->fd >= 0) {
          httpd_sess_trigger_close(c->httpd_handle, c->fd);
        }
        continue;
      }
      if (changed) {
        std::string frame;
        if (ryvo_pairing::PairingManager::encrypt_sse_event(c->snap, ++c->sse_seq, state_json, frame)) {
          if (!send_chunk_nb(c->fd, frame.data(), frame.size())) {
            c->dead = true;
          } else {
            c->last_tx_ms = now;
          }
        }
      } else if (now - c->last_tx_ms >= SSE_HEARTBEAT_MS) {
        static const char kPing[] = ": ping\n\n";
        if (!send_chunk_nb(c->fd, kPing, sizeof(kPing) - 1)) {
          c->dead = true;
        } else {
          c->last_tx_ms = now;
        }
      }
    }
  }

  void close_revoked(uint8_t key_id) {
    std::lock_guard<std::mutex> lock(this->sse_mu_);
    for (auto *c : this->sse_clients_) {
      if (c == nullptr) continue;
      if (key_id == 0 || c->snap.key_id == key_id) {
        c->dead = true;
        if (c->httpd_handle != nullptr && c->fd >= 0) {
          httpd_sess_trigger_close(c->httpd_handle, c->fd);
        }
      }
    }
  }

  static void on_revoked_trampoline_(uint8_t key_id);

 private:
  struct SseClient {
    ApiServer *owner{nullptr};
    httpd_handle_t httpd_handle{nullptr};
    int fd{-1};
    ryvo_pairing::SessionSnapshot snap{};
    uint64_t sse_seq{0};
    uint32_t last_tx_ms{0};
    bool dead{false};
  };

  static void sse_free_ctx_(void *ctx) {
    auto *c = static_cast<SseClient *>(ctx);
    if (c == nullptr) return;
    if (c->owner != nullptr) {
      std::lock_guard<std::mutex> lock(c->owner->sse_mu_);
      for (auto &slot : c->owner->sse_clients_) {
        if (slot == c) slot = nullptr;
      }
    }
    ryvo_pairing::wipe(&c->snap, sizeof(c->snap));
    delete c;
  }

  bool verify_get_(esphome::web_server_idf::AsyncWebServerRequest *req, const std::string &path,
                   ryvo_pairing::SessionSnapshot &snap, uint64_t &seq_out) {
    const auto sid_h = req->get_header("X-Ryvo-Session");
    const auto seq_h = req->get_header("X-Ryvo-Seq");
    const auto sig_h = req->get_header("X-Ryvo-Sig");
    if (!sid_h.has_value() || !seq_h.has_value() || !sig_h.has_value()) return false;
    if (!parse_u64_header(*seq_h, seq_out)) return false;
    const std::string msg = "GET\n" + path + "\n" + *sid_h + "\n" + *seq_h;
    return ryvo_pairing::instance().verify_hmac_request(*sid_h, seq_out, *sig_h, msg, snap);
  }

  bool decrypt_post_(esphome::web_server_idf::AsyncWebServerRequest *req, const std::string &path,
                     std::string &pt_out, ryvo_pairing::SessionSnapshot &snap, uint64_t &seq_out) {
    const auto sid_h = req->get_header("X-Ryvo-Session");
    const auto seq_h = req->get_header("X-Ryvo-Seq");
    if (!sid_h.has_value() || !seq_h.has_value()) return false;
    if (!parse_u64_header(*seq_h, seq_out)) return false;
    std::string body;
    if (!read_body_limited(*req, MAX_JSON_BODY, body)) return false;
    std::string ct_b64;
    if (!ryvo_pairing::json_get_string(body, "ct", ct_b64)) return false;
    return ryvo_pairing::instance().decrypt_post_request(*sid_h, seq_out, path, ct_b64, pt_out, snap);
  }

  void handle_pair_start_(esphome::web_server_idf::AsyncWebServerRequest *req) {
    std::string body;
    if (!read_body_limited(*req, MAX_JSON_BODY, body)) {
      send_plain_json(req, 400, "{\"ok\":false,\"error\":\"bad_body\"}");
      return;
    }
    std::string mode, q_c, c_nonce, label;
    ryvo_pairing::json_get_string(body, "mode", mode);
    ryvo_pairing::json_get_string(body, "q_c", q_c);
    ryvo_pairing::json_get_string(body, "c_nonce", c_nonce);
    ryvo_pairing::json_get_string(body, "label", label);
    const bool is_ap = ryvo_pairing::PairingManager::is_softap_client(*req);
    int code = 400;
    std::string resp;
    ryvo_pairing::instance().pair_start(mode, q_c, c_nonce, label, is_ap, code, resp);
    send_plain_json(req, code, resp);
  }

  void handle_pair_finish_(esphome::web_server_idf::AsyncWebServerRequest *req) {
    std::string body;
    if (!read_body_limited(*req, MAX_JSON_BODY, body)) {
      send_plain_json(req, 400, "{\"ok\":false,\"error\":\"bad_body\"}");
      return;
    }
    std::string pair_id, phone_confirm, enc_wifi;
    ryvo_pairing::json_get_string(body, "pair_id", pair_id);
    ryvo_pairing::json_get_string(body, "phone_confirm", phone_confirm);
    ryvo_pairing::json_get_string(body, "enc_wifi", enc_wifi);
    const bool is_ap = ryvo_pairing::PairingManager::is_softap_client(*req);

    bool want_wifi = false, wifi_hidden = false, is_ap_mode = false;
    std::string wifi_ssid, wifi_pass, fin_mac, board_id, err;
    uint8_t key_id = 0;
    uint8_t confirm_key[32]{};
    int code = 400;
    const bool ok = ryvo_pairing::instance().pair_finish(
        pair_id, phone_confirm, enc_wifi, is_ap,
        want_wifi, wifi_ssid, wifi_pass, wifi_hidden,
        fin_mac, key_id, board_id, confirm_key, is_ap_mode, code, err);
    ryvo_pairing::wipe(confirm_key, sizeof(confirm_key));

    if (!ok) {
      std::string out = "{\"ok\":false,\"error\":\"";
      ryvo_pairing::append_json_escaped(out, err);
      out.append("\"}");
      send_plain_json(req, code, out);
      return;
    }

    if (want_wifi) {
      std::string werr;
      const bool queued = ryvo_wifi::queue_connect(wifi_ssid, wifi_pass, wifi_hidden, werr);
      ryvo_pairing::wipe(wifi_pass.data(), wifi_pass.size());
      if (!queued) {
        ryvo_pairing::clear_pending_pair();
        std::string out = "{\"ok\":false,\"error\":\"";
        ryvo_pairing::append_json_escaped(out, werr);
        out.append("\"}");
        send_plain_json(req, 400, out);
        return;
      }
      char mac_buf[18] = "";
      esphome::get_mac_address_pretty_into_buffer(mac_buf);
      std::string out = "{\"ok\":true,\"committed\":false,\"state\":\"connecting\",\"key_id\":";
      out.append(std::to_string(key_id));
      append_str_field(out, "board_id", board_id);
      append_str_field(out, "mac", mac_buf);
      append_str_field(out, "fin_mac", fin_mac);
      out.push_back('}');
      send_plain_json(req, 202, out);
      return;
    }

    std::string out = "{\"ok\":true,\"committed\":true,\"key_id\":";
    out.append(std::to_string(key_id));
    append_str_field(out, "board_id", board_id);
    append_str_field(out, "fin_mac", fin_mac);
    out.push_back('}');
    send_plain_json(req, 200, out);
  }

  void handle_auth_hello_(esphome::web_server_idf::AsyncWebServerRequest *req) {
    std::string body;
    if (!read_body_limited(*req, MAX_JSON_BODY, body)) {
      send_plain_json(req, 400, "{\"ok\":false,\"error\":\"bad_body\"}");
      return;
    }
    int64_t key_id = 0;
    std::string c_nonce;
    ryvo_pairing::json_get_int(body, "key_id", key_id);
    ryvo_pairing::json_get_string(body, "c_nonce", c_nonce);
    int code = 400;
    std::string resp;
    ryvo_pairing::instance().auth_hello(static_cast<uint8_t>(key_id), c_nonce, code, resp);
    send_plain_json(req, code, resp);
  }

  void handle_get_state_(esphome::web_server_idf::AsyncWebServerRequest *req, const std::string &path) {
    ryvo_pairing::SessionSnapshot snap{};
    uint64_t seq = 0;
    if (!this->verify_get_(req, path, snap, seq)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return;
    }
    send_encrypted_json(req, snap, path, seq, 200, this->build_state_json_());
    ryvo_pairing::wipe(&snap, sizeof(snap));
  }

  void handle_sse_(esphome::web_server_idf::AsyncWebServerRequest *req, const std::string &path) {
    ryvo_pairing::SessionSnapshot snap{};
    uint64_t seq = 0;
    if (!this->verify_get_(req, path, snap, seq)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return;
    }

    int slot_idx = -1;
    {
      std::lock_guard<std::mutex> lock(this->sse_mu_);
      for (size_t i = 0; i < MAX_SSE_CLIENTS; i++) {
        if (this->sse_clients_[i] == nullptr || this->sse_clients_[i]->dead) {
          slot_idx = static_cast<int>(i);
          break;
        }
      }
    }
    if (slot_idx < 0) {
      ryvo_pairing::wipe(&snap, sizeof(snap));
      send_plain_json(req, 503, "{\"ok\":false,\"error\":\"too_many_streams\"}");
      return;
    }

    httpd_req_t *r = *req;
    httpd_resp_set_type(r, "text/event-stream");
    httpd_resp_set_hdr(r, "Cache-Control", "no-store");
    httpd_resp_set_hdr(r, "Connection", "keep-alive");

    auto *client = new SseClient();
    client->owner = this;
    client->httpd_handle = r->handle;
    client->fd = httpd_req_to_sockfd(r);
    client->snap = snap;
    client->sse_seq = 1;
    client->last_tx_ms = esphome::millis();
    ryvo_pairing::wipe(&snap, sizeof(snap));

    std::string initial_frame;
    if (ryvo_pairing::PairingManager::encrypt_sse_event(client->snap, 1, this->build_state_json_(), initial_frame)) {
      httpd_resp_send_chunk(r, initial_frame.data(), initial_frame.size());
    }
    r->sess_ctx = client;
    r->free_ctx = &ApiServer::sse_free_ctx_;
    {
      std::lock_guard<std::mutex> lock(this->sse_mu_);
      this->sse_clients_[slot_idx] = client;
    }
  }

  void handle_pair_devices_(esphome::web_server_idf::AsyncWebServerRequest *req, const std::string &path) {
    ryvo_pairing::SessionSnapshot snap{};
    uint64_t seq = 0;
    if (!this->verify_get_(req, path, snap, seq)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return;
    }
    std::string plain;
    ryvo_pairing::instance().list_phones_json(plain);
    send_encrypted_json(req, snap, path, seq, 200, plain);
    ryvo_pairing::wipe(&snap, sizeof(snap));
  }

  void handle_pair_open_(esphome::web_server_idf::AsyncWebServerRequest *req, const std::string &path) {
    std::string pt;
    ryvo_pairing::SessionSnapshot snap{};
    uint64_t seq = 0;
    if (!this->decrypt_post_(req, path, pt, snap, seq)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return;
    }
    std::string token, err;
    uint32_t exp_s = 0;
    if (!ryvo_pairing::instance().open_lan_window(token, exp_s, err)) {
      std::string out = "{\"ok\":false,\"error\":\"";
      ryvo_pairing::append_json_escaped(out, err);
      out.append("\"}");
      send_encrypted_json(req, snap, path, seq, 409, out);
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return;
    }
    const std::string bid = ryvo_pairing::instance().board_id_hex();
    std::string out = "{\"ok\":true,\"token\":\"";
    ryvo_pairing::append_json_escaped(out, token);
    out.append("\",\"expires_in_s\":");
    out.append(std::to_string(exp_s));
    append_str_field(out, "board_id", bid);
    append_str_field(out, "mdns", esphome::App.get_name() + ".local");
    out.push_back('}');
    ryvo_pairing::wipe(token.data(), token.size());
    send_encrypted_json(req, snap, path, seq, 200, out);
    ryvo_pairing::wipe(out.data(), out.size());
    ryvo_pairing::wipe(&snap, sizeof(snap));
  }

  void handle_pair_revoke_(esphome::web_server_idf::AsyncWebServerRequest *req, const std::string &path) {
    std::string pt;
    ryvo_pairing::SessionSnapshot snap{};
    uint64_t seq = 0;
    if (!this->decrypt_post_(req, path, pt, snap, seq)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return;
    }
    int64_t target_id = 0;
    ryvo_pairing::json_get_int(pt, "key_id", target_id);
    std::string err;
    const bool ok = ryvo_pairing::instance().revoke_phone(static_cast<uint8_t>(target_id), snap.key_id, err);
    if (!ok) {
      std::string out = "{\"ok\":false,\"error\":\"";
      ryvo_pairing::append_json_escaped(out, err);
      out.append("\"}");
      send_encrypted_json(req, snap, path, seq, 400, out);
    } else {
      send_encrypted_json(req, snap, path, seq, 200, "{\"ok\":true}");
    }
    ryvo_pairing::wipe(&snap, sizeof(snap));
  }

  void handle_cmd_(esphome::web_server_idf::AsyncWebServerRequest *req, const std::string &path) {
    std::string pt;
    ryvo_pairing::SessionSnapshot snap{};
    uint64_t seq = 0;
    if (!this->decrypt_post_(req, path, pt, snap, seq)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return;
    }

    std::string op;
    ryvo_pairing::json_get_string(pt, "op", op);
    EntityBindings ent;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      ent = this->ent_;
    }

    int code = 200;
    std::string res = "{\"ok\":true}";

    if (op == "set_relay") {
      int64_t ch = 0;
      bool state = false;
      if (!ryvo_pairing::json_get_int(pt, "ch", ch) || !ryvo_pairing::json_get_bool(pt, "state", state) ||
          ch < 1 || ch > 8 || ent.relays[ch - 1] == nullptr) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_channel\"}";
      } else {
        if (state) ent.relays[ch - 1]->turn_on();
        else ent.relays[ch - 1]->turn_off();
      }
    } else if (op == "all_off") {
      if (ent.routine_stop != nullptr) ent.routine_stop->press();
      for (int i = 0; i < 8; i++) {
        if (ent.relays[i] != nullptr) ent.relays[i]->turn_off();
      }
    } else if (op == "set_auto_mode") {
      bool state = false;
      if (!ryvo_pairing::json_get_bool(pt, "state", state) || ent.auto_mode == nullptr) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_state\"}";
      } else {
        if (state) ent.auto_mode->turn_on();
        else ent.auto_mode->turn_off();
      }
    } else if (op == "set_threshold") {
      std::string which;
      double val = 0;
      if (!ryvo_pairing::json_get_string(pt, "which", which) || !ryvo_pairing::json_get_double(pt, "value", val)) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_params\"}";
      } else if (which == "fan_temp" && ent.fan_temp_threshold != nullptr) {
        ent.fan_temp_threshold->make_call().set_value(static_cast<float>(val)).perform();
      } else if (which == "motion_timeout" && ent.motion_light_timeout != nullptr) {
        ent.motion_light_timeout->make_call().set_value(static_cast<float>(val)).perform();
      } else {
        code = 400;
        res = "{\"ok\":false,\"error\":\"unknown_threshold\"}";
      }
    } else if (op == "timer_cmd") {
      std::string cmd;
      if (!ryvo_pairing::json_get_string(pt, "cmd", cmd) || ent.timer_command == nullptr) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_timer_cmd\"}";
      } else {
        ent.timer_command->make_call().set_value(cmd).perform();
      }
    } else if (op == "timer_cancel_all") {
      if (ent.timer_cancel_all != nullptr) ent.timer_cancel_all->press();
    } else if (op == "routine_set") {
      int64_t slot = 0;
      std::string val;
      if (!ryvo_pairing::json_get_int(pt, "slot", slot) || slot < 1 || slot > 6 ||
          !ryvo_pairing::json_get_string(pt, "value", val) || ent.routine_slots[slot - 1] == nullptr) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_routine\"}";
      } else {
        ent.routine_slots[slot - 1]->make_call().set_value(val).perform();
      }
    } else if (op == "routine_run") {
      int64_t slot = 0;
      if (!ryvo_pairing::json_get_int(pt, "slot", slot) || slot < 1 || slot > 6 ||
          ent.routine_runs[slot - 1] == nullptr) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_slot\"}";
      } else {
        ent.routine_runs[slot - 1]->press();
      }
    } else if (op == "routine_stop") {
      if (ent.routine_stop != nullptr) ent.routine_stop->press();
    } else if (op == "routine_queue_cancel") {
      if (ent.routine_queue_cancel != nullptr) ent.routine_queue_cancel->press();
    } else if (op == "save_switches") {
      std::string names;
      int64_t hidden = -1;
      if (ryvo_pairing::json_get_string(pt, "names", names) && ent.switch_names != nullptr) {
        ent.switch_names->make_call().set_value(names).perform();
      }
      if (ryvo_pairing::json_get_int(pt, "hidden", hidden) && hidden >= 0 && hidden <= 255 &&
          ent.hidden_switches != nullptr) {
        ent.hidden_switches->make_call().set_value(static_cast<float>(hidden)).perform();
      }
    } else if (op == "update_check") {
      if (ent.check_updates != nullptr) ent.check_updates->press();
    } else if (op == "update_install") {
      if (ent.fw_update != nullptr) ent.fw_update->perform(false);
    } else if (op == "wifi_scan") {
      std::string err;
      if (ryvo_wifi::start_scan(err)) {
        res = "{\"ok\":true,\"scanning\":true}";
      } else {
        code = err == "busy" ? 409 : 500;
        res = "{\"ok\":false,\"error\":\"" + err + "\"}";
      }
    } else if (op == "wifi_scan_results") {
      res = ryvo_wifi::build_scan_json();
    } else if (op == "wifi_connect") {
      std::string ssid, password, err;
      bool hidden = false;
      ryvo_pairing::json_get_string(pt, "ssid", ssid);
      ryvo_pairing::json_get_string(pt, "password", password);
      ryvo_pairing::json_get_bool(pt, "hidden", hidden);
      const bool ok = ryvo_wifi::queue_connect(ssid, password, hidden, err);
      ryvo_pairing::wipe(password.data(), password.size());
      if (ok) {
        code = 202;
        res = "{\"ok\":true,\"state\":\"connecting\"}";
      } else {
        code = err == "busy" ? 409 : 400;
        res = "{\"ok\":false,\"error\":\"" + err + "\"}";
      }
    } else if (op == "wifi_cancel") {
      std::string err;
      const bool ok = ryvo_wifi::request_cancel(err);
      res = ok ? "{\"ok\":true}" : "{\"ok\":false,\"error\":\"idle\"}";
    } else {
      code = 400;
      res = "{\"ok\":false,\"error\":\"unknown_op\"}";
    }

    ryvo_pairing::wipe(pt.data(), pt.size());
    send_encrypted_json(req, snap, path, seq, code, res);
    ryvo_pairing::wipe(&snap, sizeof(snap));
  }

  void handle_ota_upload_(esphome::web_server_idf::AsyncWebServerRequest *req, const std::string &path) {
    const auto sid_h = req->get_header("X-Ryvo-Session");
    const auto seq_h = req->get_header("X-Ryvo-Seq");
    const auto sha_h = req->get_header("X-Ryvo-Body-Sha256");
    const auto size_h = req->get_header("X-Ryvo-Body-Size");
    const auto sig_h = req->get_header("X-Ryvo-Sig");
    uint64_t seq = 0, declared_size = 0;
    uint8_t expect_sha[32]{};
    if (!sid_h.has_value() || !seq_h.has_value() || !sha_h.has_value() ||
        !size_h.has_value() || !sig_h.has_value() ||
        !parse_u64_header(*seq_h, seq) || !parse_u64_header(*size_h, declared_size) ||
        !ryvo_pairing::from_hex(*sha_h, expect_sha, 32)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return;
    }

    const std::string signed_msg = "U\n" + path + "\n" + *sid_h + "\n" + *seq_h + "\n" + *sha_h + "\n" + *size_h;
    ryvo_pairing::SessionSnapshot snap{};
    if (!ryvo_pairing::instance().verify_hmac_request(*sid_h, seq, *sig_h, signed_msg, snap)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return;
    }

    httpd_req_t *r = *req;
    if (declared_size == 0 || declared_size != r->content_len || declared_size > 2u * 1024u * 1024u) {
      send_encrypted_json(req, snap, path, seq, 400, "{\"ok\":false,\"error\":\"invalid_size\"}");
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return;
    }

    const esp_partition_t *target = esp_ota_get_next_update_partition(nullptr);
    esp_ota_handle_t ota_handle = 0;
    if (target == nullptr || esp_ota_begin(target, OTA_WITH_SEQUENTIAL_WRITES, &ota_handle) != ESP_OK) {
      send_encrypted_json(req, snap, path, seq, 500, "{\"ok\":false,\"error\":\"ota_begin_failed\"}");
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return;
    }

    mbedtls_sha256_context sha;
    mbedtls_sha256_init(&sha);
    mbedtls_sha256_starts(&sha, 0);

    std::vector<uint8_t> buf(2048);
    size_t received = 0;
    bool write_ok = true;
    while (received < r->content_len) {
      const size_t want = std::min(buf.size(), r->content_len - received);
      const int n = httpd_req_recv(r, reinterpret_cast<char *>(buf.data()), want);
      if (n <= 0) {
        if (n == HTTPD_SOCK_ERR_TIMEOUT) continue;
        write_ok = false;
        break;
      }
      mbedtls_sha256_update(&sha, buf.data(), static_cast<size_t>(n));
      if (esp_ota_write(ota_handle, buf.data(), static_cast<size_t>(n)) != ESP_OK) {
        write_ok = false;
        break;
      }
      received += static_cast<size_t>(n);
    }

    uint8_t got_sha[32]{};
    mbedtls_sha256_finish(&sha, got_sha);
    mbedtls_sha256_free(&sha);

    if (!write_ok || received != declared_size || !ryvo_pairing::ct_equal(got_sha, expect_sha, 32)) {
      esp_ota_abort(ota_handle);
      send_encrypted_json(req, snap, path, seq, 400, "{\"ok\":false,\"error\":\"sha256_mismatch\"}");
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return;
    }

    if (esp_ota_end(ota_handle) != ESP_OK) {
      send_encrypted_json(req, snap, path, seq, 400, "{\"ok\":false,\"error\":\"ota_verify_failed\"}");
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return;
    }

    if (esp_ota_set_boot_partition(target) != ESP_OK) {
      send_encrypted_json(req, snap, path, seq, 500, "{\"ok\":false,\"error\":\"set_boot_failed\"}");
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return;
    }

    send_encrypted_json(req, snap, path, seq, 200, "{\"ok\":true,\"restarting\":true}");
    ryvo_pairing::wipe(&snap, sizeof(snap));
    ryvo_pairing::instance().schedule_reboot(800u);
  }

  std::string build_state_json_() {
    EntityBindings ent;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      ent = this->ent_;
    }

    std::string out;
    out.reserve(1024);
    out.append("{\"relays\":[");
    for (int i = 0; i < 8; i++) {
      if (i > 0) out.push_back(',');
      append_bool(out, ent.relays[i] != nullptr && ent.relays[i]->state);
    }
    out.append("],\"auto_mode\":");
    append_bool(out, ent.auto_mode != nullptr && ent.auto_mode->state);
    out.append(",\"fan_temp_threshold\":");
    if (ent.fan_temp_threshold != nullptr && !std::isnan(ent.fan_temp_threshold->state)) {
      char b[24];
      snprintf(b, sizeof(b), "%.1f", ent.fan_temp_threshold->state);
      out.append(b);
    } else {
      out.append("28.0");
    }
    out.append(",\"motion_light_timeout\":");
    if (ent.motion_light_timeout != nullptr && !std::isnan(ent.motion_light_timeout->state)) {
      char b[24];
      snprintf(b, sizeof(b), "%.0f", ent.motion_light_timeout->state);
      out.append(b);
    } else {
      out.append("60");
    }
    out.append(",\"hidden_switches\":");
    if (ent.hidden_switches != nullptr && !std::isnan(ent.hidden_switches->state)) {
      out.append(std::to_string(static_cast<int>(ent.hidden_switches->state)));
    } else {
      out.append("0");
    }
    append_str_field(out, "switch_names", ent.switch_names != nullptr ? ent.switch_names->state : "");
    append_str_field(out, "active_timers", ent.active_timers != nullptr ? ent.active_timers->state : "[]");
    append_str_field(out, "routine_state", ent.routine_state != nullptr ? ent.routine_state->state : "");
    out.append(",\"routines\":[");
    for (int i = 0; i < 6; i++) {
      if (i > 0) out.push_back(',');
      out.push_back('"');
      if (ent.routine_slots[i] != nullptr) {
        ryvo_pairing::append_json_escaped(out, ent.routine_slots[i]->state);
      }
      out.push_back('"');
    }
    out.append("],\"temp\":");
    append_num_or_null(out, ent.temp, 1);
    out.append(",\"hum\":");
    append_num_or_null(out, ent.hum, 0);
    out.append(",\"press\":");
    append_num_or_null(out, ent.press, 0);
    out.append(",\"mq2\":");
    append_num_or_null(out, ent.mq2, 2);
    out.append(",\"rssi\":");
    append_num_or_null(out, ent.rssi, 0);
    out.append(",\"motion\":");
    append_bool(out, ent.motion != nullptr && ent.motion->state);
    out.append(",\"bme_connected\":");
    append_bool(out, ent.bme_conn != nullptr && ent.bme_conn->state);
    out.append(",\"mcp_connected\":");
    append_bool(out, ent.mcp_conn != nullptr && ent.mcp_conn->state);
    out.append(",\"uptime_s\":");
    out.append(std::to_string(esphome::millis() / 1000u));
    append_str_field(out, "board_id", ryvo_pairing::instance().board_id_hex());
    append_str_field(out, "friendly_name", esphome::App.get_friendly_name());
    append_str_field(out, "upd_status", ent.upd_status != nullptr ? ent.upd_status->state : "");
    out.append(",\"upd_progress\":");
    append_num_or_null(out, ent.upd_progress, 0);
    if (ent.fw_update != nullptr) {
      append_str_field(out, "cur_ver", ent.fw_update->update_info.current_version);
      append_str_field(out, "lat_ver", ent.fw_update->update_info.latest_version);
      append_str_field(out, "rel_summary", ent.fw_update->update_info.summary);
      append_str_field(out, "rel_url", ent.fw_update->update_info.release_url);
      out.append(",\"upd_avail\":");
      append_bool(out, ent.fw_update->state == esphome::update::UPDATE_STATE_AVAILABLE);
    }
    out.append(",\"wifi\":");
    out.append(ryvo_wifi::build_status_json());
    out.push_back('}');
    return out;
  }

  bool registered_{false};
  std::mutex mu_;
  EntityBindings ent_{};
  std::mutex sse_mu_;
  SseClient *sse_clients_[MAX_SSE_CLIENTS]{};
  uint32_t last_state_hash_{0};
};

inline ApiServer &instance() {
  static ApiServer inst;
  return inst;
}

inline void ApiServer::on_revoked_trampoline_(uint8_t key_id) {
  instance().close_revoked(key_id);
}

inline void bind_entities(const EntityBindings &b) { instance().bind(b); }
inline void register_early() { instance().register_early(); }
inline void tick() { instance().tick(); }

}  // namespace ryvo_pairing_api

#endif  // USE_ESP32 && RYVO_PAIRED_ONLY
