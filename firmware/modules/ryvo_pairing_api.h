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

#include <esp_app_desc.h>
#include <esp_app_format.h>
#include <esp_crt_bundle.h>
#include <esp_http_client.h>
#include <esp_ota_ops.h>
#include <esp_partition.h>
#include <esp_http_server.h>
#include <freertos/FreeRTOS.h>
#include <freertos/task.h>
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

#include "ryvo_ota_meta.h"
#include "ryvo_pairing.h"
#include "ryvo_wifi_manager.h"

namespace ryvo_pairing_api {

static const char *const TAG = "ryvo_api";
static constexpr int RYVO_PROTO_VER = 1;
static const char *const RYVO_MIN_APP_VER = "1.1.0";
static constexpr size_t MAX_JSON_BODY = 4096;
static constexpr size_t MAX_MANIFEST_BODY = 16384;
static constexpr size_t MAX_SSE_CLIENTS = 4;
static constexpr uint32_t SSE_HEARTBEAT_MS = 15000u;
static constexpr size_t HTTPD_STACK_SIZE_BYTES = 16384u;

#if defined(ESPHOME_PROJECT_NAME) && defined(ESPHOME_PROJECT_VERSION)
extern const ryvo_ota_meta::RyvoImageMeta kRyvoImageMeta
    __attribute__((section(".rodata_custom_desc"), used)) = {
    ryvo_ota_meta::RYVO_META_MAGIC,
    ryvo_ota_meta::RYVO_META_VER,
    static_cast<uint16_t>(RYVO_PROTO_VER),
    ESPHOME_PROJECT_NAME,
    ESPHOME_PROJECT_VERSION,
};
#endif

inline std::string current_ryvo_version() {
#ifdef ESPHOME_PROJECT_VERSION
  return std::string(ESPHOME_PROJECT_VERSION);
#else
  const esp_app_desc_t *running = esp_app_get_description();
  return (running != nullptr) ? std::string(running->version) : "";
#endif
}

inline std::string current_ryvo_project() {
#ifdef ESPHOME_PROJECT_NAME
  return std::string(ESPHOME_PROJECT_NAME);
#else
  const esp_app_desc_t *running = esp_app_get_description();
  return (running != nullptr) ? std::string(running->project_name) : "";
#endif
}

inline bool is_newer_semver(const std::string &incoming, const std::string &current) {
  return ryvo_ota_meta::is_newer_semver(incoming, current);
}

inline std::string resolve_manifest_bin_url(const std::string &manifest_url, const std::string &path) {
  if (path.rfind("https://", 0) == 0) return path;
  if (path.rfind("http://", 0) == 0) return "";  // refuse plaintext HTTP firmware URLs
  const size_t slash = manifest_url.rfind('/');
  if (slash == std::string::npos) return "";
  return manifest_url.substr(0, slash + 1) + path;
}

inline bool extract_manifest_ota_fields(const std::string &json, std::string &proj_out, std::string &ver_out,
                                        std::string &path_out, std::string &sha256_out,
                                        std::string &title_out, std::string &summary_out,
                                        std::string &rel_url_out) {
  proj_out.clear();
  ver_out.clear();
  path_out.clear();
  sha256_out.clear();
  title_out.clear();
  summary_out.clear();
  rel_url_out.clear();
  ryvo_pairing::json_get_string(json, "project_name", proj_out);
  ryvo_pairing::json_get_string(json, "version", ver_out);
  ryvo_pairing::json_get_string(json, "name", title_out);
  const size_t ota_pos = json.find("\"ota\"");
  if (ota_pos == std::string::npos) return false;
  const size_t brace = json.find('{', ota_pos);
  if (brace == std::string::npos) return false;
  int depth = 0;
  size_t end = brace;
  bool in_str = false;
  for (; end < json.size(); end++) {
    const char c = json[end];
    if (in_str) {
      if (c == '\\') {
        end++;
        continue;
      }
      if (c == '"') in_str = false;
      continue;
    }
    if (c == '"') in_str = true;
    else if (c == '{') depth++;
    else if (c == '}') {
      depth--;
      if (depth == 0) break;
    }
  }
  if (end >= json.size()) return false;
  const std::string ota_obj = json.substr(brace, end - brace + 1);
  ryvo_pairing::json_get_string(ota_obj, "path", path_out);
  ryvo_pairing::json_get_string(ota_obj, "sha256", sha256_out);
  ryvo_pairing::json_get_string(ota_obj, "summary", summary_out);
  ryvo_pairing::json_get_string(ota_obj, "release_url", rel_url_out);
  return !path_out.empty();
}

inline bool is_valid_room_name(const std::string &s) {
  if (s.empty() || s.size() > 40) return false;
  for (unsigned char c : s) {
    if (c < 0x20 || c == 0x7F) return false;
  }
  return true;
}

struct EntityBindings {
  esphome::switch_::Switch *relays[8]{};
  esphome::switch_::Switch *auto_mode{nullptr};
  esphome::number::Number *fan_temp_threshold{nullptr};
  esphome::number::Number *motion_light_timeout{nullptr};
  esphome::number::Number *hidden_switches{nullptr};
  esphome::text::Text *switch_names{nullptr};
  esphome::text::Text *room_name{nullptr};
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

// Optional Relay LED bindings: bound separately by modules/pairing_relay_leds.yaml
// so nodes without a wired LED strip still compile and honestly report relay_led: null.
struct RelayLedBindings {
  esphome::switch_::Switch *sync{nullptr};
  esphome::number::Number *brightness{nullptr};
  esphome::number::Number *map{nullptr};
  esphome::number::Number *on_colors[8]{};
  esphome::number::Number *off_colors[8]{};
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

inline const char *http_status_line(int code) {
  switch (code) {
    case 200:
      return "200 OK";
    case 202:
      return "202 Accepted";
    case 400:
      return "400 Bad Request";
    case 401:
      return "401 Unauthorized";
    case 403:
      return "403 Forbidden";
    case 404:
      return "404 Not Found";
    case 409:
      return "409 Conflict";
    case 413:
      return "413 Payload Too Large";
    case 429:
      return "429 Too Many Requests";
    case 503:
      return "503 Service Unavailable";
    default:
      return "500 Internal Server Error";
  }
}

inline bool get_req_header(httpd_req_t *r, const char *name, std::string &out) {
  out.clear();
  const size_t len = httpd_req_get_hdr_value_len(r, name);
  if (len == 0 || len > 512) return false;
  out.resize(len);
  if (httpd_req_get_hdr_value_str(r, name, out.data(), len + 1) != ESP_OK) {
    out.clear();
    return false;
  }
  return true;
}

inline std::string get_req_path(httpd_req_t *r) {
  const char *uri = (r != nullptr && r->uri != nullptr) ? r->uri : "/";
  const char *q = strchr(uri, '?');
  const size_t len = (q != nullptr) ? static_cast<size_t>(q - uri) : strlen(uri);
  return std::string(uri, len);
}

inline void send_plain_json(httpd_req_t *req, int code, const std::string &body) {
  httpd_resp_set_status(req, http_status_line(code));
  httpd_resp_set_type(req, "application/json");
  httpd_resp_set_hdr(req, "Accept-Ranges", "none");
  httpd_resp_set_hdr(req, "Access-Control-Allow-Origin", "*");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  httpd_resp_send(req, body.data(), static_cast<ssize_t>(body.size()));
}

inline void send_plain_text(httpd_req_t *req, int code, const char *text) {
  httpd_resp_set_status(req, http_status_line(code));
  httpd_resp_set_type(req, "text/plain");
  httpd_resp_set_hdr(req, "Accept-Ranges", "none");
  httpd_resp_set_hdr(req, "Access-Control-Allow-Origin", "*");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  httpd_resp_send(req, text, HTTPD_RESP_USE_STRLEN);
}

inline void send_encrypted_json(httpd_req_t *req,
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

class ApiServer {
 public:
  void bind(const EntityBindings &b) {
    std::lock_guard<std::mutex> lock(this->mu_);
    this->ent_ = b;
  }

  void bind_relay_leds(const RelayLedBindings &lb) {
    std::lock_guard<std::mutex> lock(this->mu_);
    this->led_ = lb;
  }

  void set_manifest_url(const std::string &url) {
    std::lock_guard<std::mutex> lock(this->mu_);
    this->manifest_url_ = url;
  }

  void register_early() {
    if (this->registered_) return;
    this->registered_ = true;
    ryvo_wifi::set_callbacks(&ryvo_pairing::commit_pending_pair, &ryvo_pairing::clear_pending_pair);
    ryvo_pairing::set_reset_wipe_cb(&ryvo_wifi::clear_saved_wifi);
    ryvo_pairing::set_session_revoked_cb(&ApiServer::on_revoked_trampoline_);
    ESP_LOGI(TAG, "Paired-only /ryvo/v1/* handler registered (web control page removed)");
#if defined(ESPHOME_PROJECT_NAME) && defined(ESPHOME_PROJECT_VERSION)
    // Reference kRyvoImageMeta so --gc-sections retains it in .rodata_custom_desc (offset 288).
    ESP_LOGI(TAG, "Ryvo firmware metadata: project=%s version=%s proto=%u",
             kRyvoImageMeta.project_name, kRyvoImageMeta.project_version,
             static_cast<unsigned>(kRyvoImageMeta.proto_ver));
#endif
  }

  void start_server() {
    if (this->httpd_ != nullptr) return;
    uint16_t port = 80;
    if (esphome::web_server_base::global_web_server_base != nullptr) {
      port = esphome::web_server_base::global_web_server_base->get_port();
    }
    // Start dedicated ESP-IDF httpd directly with a 16 KB task stack instead of
    // ESPHome WebServerBase's 4352-byte stack, which overflows during ECDH / AES-GCM / state replies.
    httpd_config_t config = HTTPD_DEFAULT_CONFIG();
    config.stack_size = HTTPD_STACK_SIZE_BYTES;
    config.server_port = port;
    config.lru_purge_enable = true;
    config.uri_match_fn = [](const char *, const char *, size_t) { return true; };
    config.close_fn = &ApiServer::safe_close_with_shutdown_;

    if (httpd_start(&this->httpd_, &config) != ESP_OK) {
      this->httpd_ = nullptr;
      ESP_LOGE(TAG, "Failed to start paired-only HTTP server on port %u", static_cast<unsigned>(port));
      return;
    }

    const httpd_uri_t h_get = {
        .uri = "",
        .method = HTTP_GET,
        .handler = &ApiServer::httpd_dispatch_trampoline_,
        .user_ctx = this,
    };
    const httpd_uri_t h_post = {
        .uri = "",
        .method = HTTP_POST,
        .handler = &ApiServer::httpd_dispatch_trampoline_,
        .user_ctx = this,
    };
    const httpd_uri_t h_opt = {
        .uri = "",
        .method = HTTP_OPTIONS,
        .handler = &ApiServer::httpd_dispatch_trampoline_,
        .user_ctx = this,
    };
    httpd_register_uri_handler(this->httpd_, &h_get);
    httpd_register_uri_handler(this->httpd_, &h_post);
    httpd_register_uri_handler(this->httpd_, &h_opt);
    ESP_LOGI(TAG, "Started paired-only HTTP server on port %u (stack=%u)",
             static_cast<unsigned>(port), static_cast<unsigned>(config.stack_size));
  }

  static void safe_close_with_shutdown_(httpd_handle_t, int sockfd) {
    shutdown(sockfd, SHUT_RD);
    close(sockfd);
  }

  static esp_err_t httpd_dispatch_trampoline_(httpd_req_t *r) {
    auto *self = static_cast<ApiServer *>(r->user_ctx);
    if (self != nullptr) self->handle_request_(r);
    return ESP_OK;
  }

  void handle_request_(httpd_req_t *request) {
    const std::string path = get_req_path(request);
    const auto method = request->method;

    if (path.rfind("/ryvo/v1/", 0) != 0) {
      send_plain_text(request, 404,
                      "Ryvo web control is disabled. Use the paired Ryvo Android app.");
      return;
    }

    if (method == HTTP_POST && path == "/ryvo/v1/pair/start") {
      this->handle_pair_start_(request);
      return;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/pair/wifi") {
      this->handle_pair_wifi_(request);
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

  bool verify_get_(httpd_req_t *req, const std::string &path,
                   ryvo_pairing::SessionSnapshot &snap, uint64_t &seq_out) {
    std::string sid_h, seq_h, sig_h;
    if (!get_req_header(req, "X-Ryvo-Session", sid_h) ||
        !get_req_header(req, "X-Ryvo-Seq", seq_h) ||
        !get_req_header(req, "X-Ryvo-Sig", sig_h)) return false;
    if (!parse_u64_header(seq_h, seq_out)) return false;
    const std::string msg = "GET\n" + path + "\n" + sid_h + "\n" + seq_h;
    return ryvo_pairing::instance().verify_hmac_request(sid_h, seq_out, sig_h, msg, snap);
  }

  bool decrypt_post_(httpd_req_t *req, const std::string &path,
                     std::string &pt_out, ryvo_pairing::SessionSnapshot &snap, uint64_t &seq_out) {
    std::string sid_h, seq_h;
    if (!get_req_header(req, "X-Ryvo-Session", sid_h) ||
        !get_req_header(req, "X-Ryvo-Seq", seq_h)) return false;
    if (!parse_u64_header(seq_h, seq_out)) return false;
    std::string body;
    if (!read_body_limited(req, MAX_JSON_BODY, body)) return false;
    std::string ct_b64;
    if (!ryvo_pairing::json_get_string(body, "ct", ct_b64)) return false;
    return ryvo_pairing::instance().decrypt_post_request(sid_h, seq_out, path, ct_b64, pt_out, snap);
  }

  void handle_pair_start_(httpd_req_t *req) {
    std::string body;
    if (!read_body_limited(req, MAX_JSON_BODY, body)) {
      send_plain_json(req, 400, "{\"ok\":false,\"error\":\"bad_body\"}");
      return;
    }
    std::string mode, q_c, c_nonce, label;
    ryvo_pairing::json_get_string(body, "mode", mode);
    ryvo_pairing::json_get_string(body, "q_c", q_c);
    ryvo_pairing::json_get_string(body, "c_nonce", c_nonce);
    ryvo_pairing::json_get_string(body, "label", label);
    const bool is_ap = ryvo_pairing::PairingManager::is_softap_client(req);
    int code = 400;
    std::string resp;
    ryvo_pairing::instance().pair_start(mode, q_c, c_nonce, label, is_ap, code, resp);
    send_plain_json(req, code, resp);
  }

  void handle_pair_wifi_(httpd_req_t *req) {
    if (!ryvo_pairing::PairingManager::is_softap_client(req)) {
      send_plain_json(req, 403, "{\"ok\":false,\"error\":\"hotspot_only\"}");
      return;
    }
    std::string body;
    if (!read_body_limited(req, MAX_JSON_BODY, body)) {
      send_plain_json(req, 400, "{\"ok\":false,\"error\":\"bad_body\"}");
      return;
    }
    std::string pair_id, ct_b64;
    int64_t seq_i = 0;
    if (!ryvo_pairing::json_get_string(body, "pair_id", pair_id) ||
        !ryvo_pairing::json_get_int(body, "seq", seq_i) || seq_i <= 0 ||
        !ryvo_pairing::json_get_string(body, "ct", ct_b64)) {
      send_plain_json(req, 400, "{\"ok\":false,\"error\":\"invalid_params\"}");
      return;
    }
    const uint64_t seq = static_cast<uint64_t>(seq_i);
    uint8_t confirm_key[32]{};
    std::string pt;
    int err_code = 401;
    std::string err;
    if (!ryvo_pairing::instance().decrypt_pair_wifi(pair_id, seq, ct_b64, pt, confirm_key, err_code, err)) {
      ryvo_pairing::wipe(confirm_key, sizeof(confirm_key));
      send_plain_json(req, err_code, "{\"ok\":false,\"error\":\"" + err + "\"}");
      return;
    }

    std::string action;
    ryvo_pairing::json_get_string(pt, "action", action);
    int code = 200;
    std::string res;
    if (action == "scan") {
      std::string serr;
      if (ryvo_wifi::start_scan(serr)) {
        res = "{\"ok\":true,\"scanning\":true}";
      } else {
        code = serr == "busy" ? 409 : 500;
        res = "{\"ok\":false,\"error\":\"" + serr + "\"}";
      }
    } else if (action == "results") {
      res = ryvo_wifi::build_scan_json();
    } else {
      code = 400;
      res = "{\"ok\":false,\"error\":\"unknown_action\"}";
    }
    ryvo_pairing::wipe(pt.data(), pt.size());

    std::string env;
    const bool ok_enc = ryvo_pairing::PairingManager::encrypt_pair_wifi_reply(
        confirm_key, pair_id, seq, code, res, env);
    ryvo_pairing::wipe(confirm_key, sizeof(confirm_key));
    if (!ok_enc) {
      send_plain_json(req, 500, "{\"ok\":false,\"error\":\"encrypt_failed\"}");
      return;
    }
    send_plain_json(req, code, env);
  }

  void handle_pair_finish_(httpd_req_t *req) {
    std::string body;
    if (!read_body_limited(req, MAX_JSON_BODY, body)) {
      send_plain_json(req, 400, "{\"ok\":false,\"error\":\"bad_body\"}");
      return;
    }
    std::string pair_id, phone_confirm, enc_wifi;
    ryvo_pairing::json_get_string(body, "pair_id", pair_id);
    ryvo_pairing::json_get_string(body, "phone_confirm", phone_confirm);
    ryvo_pairing::json_get_string(body, "enc_wifi", enc_wifi);
    const bool is_ap = ryvo_pairing::PairingManager::is_softap_client(req);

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

  void handle_auth_hello_(httpd_req_t *req) {
    std::string body;
    if (!read_body_limited(req, MAX_JSON_BODY, body)) {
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

  void handle_get_state_(httpd_req_t *req, const std::string &path) {
    ryvo_pairing::SessionSnapshot snap{};
    uint64_t seq = 0;
    if (!this->verify_get_(req, path, snap, seq)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return;
    }
    send_encrypted_json(req, snap, path, seq, 200, this->build_state_json_());
    ryvo_pairing::wipe(&snap, sizeof(snap));
  }

  void handle_sse_(httpd_req_t *req, const std::string &path) {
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

    httpd_req_t *r = req;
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

  void handle_pair_devices_(httpd_req_t *req, const std::string &path) {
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

  void handle_pair_open_(httpd_req_t *req, const std::string &path) {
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
    append_str_field(out, "mdns", ryvo_pairing::hostname() + ".local");
    out.push_back('}');
    ryvo_pairing::wipe(token.data(), token.size());
    send_encrypted_json(req, snap, path, seq, 200, out);
    ryvo_pairing::wipe(out.data(), out.size());
    ryvo_pairing::wipe(&snap, sizeof(snap));
  }

  void handle_pair_revoke_(httpd_req_t *req, const std::string &path) {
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

  void handle_cmd_(httpd_req_t *req, const std::string &path) {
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
    RelayLedBindings led;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      ent = this->ent_;
      led = this->led_;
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
      bool updated = false;
      if (ryvo_pairing::json_get_string(pt, "names", names) && ent.switch_names != nullptr) {
        ent.switch_names->make_call().set_value(names).perform();
        updated = true;
      }
      if (ryvo_pairing::json_get_int(pt, "hidden", hidden)) {
        if (hidden < 0 || hidden > 255 || ent.hidden_switches == nullptr) {
          code = 400;
          res = "{\"ok\":false,\"error\":\"invalid_hidden_mask\"}";
        } else {
          ent.hidden_switches->make_call().set_value(static_cast<float>(hidden)).perform();
          updated = true;
        }
      }
      if (code == 200 && !updated) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"missing_switch_fields\"}";
      }
    } else if (op == "set_relay_led_sync") {
      bool state = false;
      if (!ryvo_pairing::json_get_bool(pt, "state", state) || led.sync == nullptr) {
        code = led.sync == nullptr ? 404 : 400;
        res = led.sync == nullptr ? "{\"ok\":false,\"error\":\"relay_led_unavailable\"}"
                                  : "{\"ok\":false,\"error\":\"invalid_state\"}";
      } else {
        if (state) led.sync->turn_on();
        else led.sync->turn_off();
      }
    } else if (op == "set_relay_led_brightness") {
      double val = 0;
      if (led.brightness == nullptr) {
        code = 404;
        res = "{\"ok\":false,\"error\":\"relay_led_unavailable\"}";
      } else if (!ryvo_pairing::json_get_double(pt, "value", val) || std::isnan(val) || val < 0 || val > 100) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_brightness\"}";
      } else {
        led.brightness->make_call().set_value(static_cast<float>(val)).perform();
      }
    } else if (op == "set_relay_led_map") {
      int64_t mask = -1;
      if (led.map == nullptr) {
        code = 404;
        res = "{\"ok\":false,\"error\":\"relay_led_unavailable\"}";
      } else if (!ryvo_pairing::json_get_int(pt, "mask", mask) || mask < 0 || mask > 255) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_mask\"}";
      } else {
        led.map->make_call().set_value(static_cast<float>(mask)).perform();
      }
    } else if (op == "set_relay_led_color") {
      int64_t ch = 0;
      bool on = false;
      int64_t rgb = -1;
      if (!ryvo_pairing::json_get_int(pt, "ch", ch) || ch < 1 || ch > 8 ||
          !ryvo_pairing::json_get_bool(pt, "on", on) ||
          !ryvo_pairing::json_get_int(pt, "rgb", rgb) || rgb < 0 || rgb > 0xFFFFFF) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_led_color\"}";
      } else {
        auto *num = on ? led.on_colors[ch - 1] : led.off_colors[ch - 1];
        if (num == nullptr) {
          code = 404;
          res = "{\"ok\":false,\"error\":\"relay_led_unavailable\"}";
        } else {
          num->make_call().set_value(static_cast<float>(rgb)).perform();
        }
      }
    } else if (op == "set_room_name") {
      std::string name;
      if (!ryvo_pairing::json_get_string(pt, "name", name) || !is_valid_room_name(name) ||
          ent.room_name == nullptr) {
        code = ent.room_name == nullptr ? 404 : 400;
        res = ent.room_name == nullptr ? "{\"ok\":false,\"error\":\"room_name_unavailable\"}"
                                       : "{\"ok\":false,\"error\":\"invalid_room_name\"}";
      } else {
        ent.room_name->make_call().set_value(name).perform();
      }
    } else if (op == "update_check") {
      std::string err;
      if (!this->start_manifest_task_(false, err)) {
        code = err == "busy" ? 409 : 400;
        res = "{\"ok\":false,\"error\":\"" + err + "\"}";
      } else {
        code = 202;
        res = "{\"ok\":true,\"checking\":true}";
      }
    } else if (op == "update_install") {
      if (ent.fw_update == nullptr) {
        code = 404;
        res = "{\"ok\":false,\"error\":\"update_unavailable\"}";
      } else {
        std::string err;
        if (!this->start_manifest_task_(true, err)) {
          code = (err == "downgrade_rejected" || err == "busy") ? 409 : 400;
          res = "{\"ok\":false,\"error\":\"" + err + "\"}";
        } else {
          code = 202;
          res = "{\"ok\":true,\"installing\":true}";
        }
      }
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

  void handle_ota_upload_(httpd_req_t *req, const std::string &path) {
    std::string sid_h, seq_h, sha_h, size_h, sig_h;
    uint64_t seq = 0, declared_size = 0;
    uint8_t expect_sha[32]{};
    if (!get_req_header(req, "X-Ryvo-Session", sid_h) ||
        !get_req_header(req, "X-Ryvo-Seq", seq_h) ||
        !get_req_header(req, "X-Ryvo-Body-Sha256", sha_h) ||
        !get_req_header(req, "X-Ryvo-Body-Size", size_h) ||
        !get_req_header(req, "X-Ryvo-Sig", sig_h) ||
        !parse_u64_header(seq_h, seq) || !parse_u64_header(size_h, declared_size) ||
        !ryvo_pairing::from_hex(sha_h, expect_sha, 32)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return;
    }

    const std::string signed_msg = "U\n" + path + "\n" + sid_h + "\n" + seq_h + "\n" + sha_h + "\n" + size_h;
    ryvo_pairing::SessionSnapshot snap{};
    if (!ryvo_pairing::instance().verify_hmac_request(sid_h, seq, sig_h, signed_msg, snap)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return;
    }

    httpd_req_t *r = req;
    if (declared_size == 0 || declared_size != r->content_len || declared_size > 2u * 1024u * 1024u) {
      send_encrypted_json(req, snap, path, seq, 400, "{\"ok\":false,\"error\":\"invalid_size\"}");
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return;
    }

    const std::string cur_ver = current_ryvo_version();
    const std::string expected_project = current_ryvo_project();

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
    std::vector<uint8_t> hdr_probe;
    hdr_probe.reserve(ryvo_ota_meta::APP_HEADER_PROBE_LEN);
    bool header_checked = false;
    int header_err_code = 0;
    std::string header_err;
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
      if (!header_checked) {
        const size_t need = std::min(ryvo_ota_meta::APP_HEADER_PROBE_LEN - hdr_probe.size(), static_cast<size_t>(n));
        hdr_probe.insert(hdr_probe.end(), buf.data(), buf.data() + need);
        if (hdr_probe.size() == ryvo_ota_meta::APP_HEADER_PROBE_LEN) {
          header_checked = true;
          if (!ryvo_ota_meta::validate_ryvo_image_meta(hdr_probe.data(), hdr_probe.size(),
                                                       expected_project, cur_ver, header_err_code, header_err)) {
            write_ok = false;
            break;
          }
        }
      }
      if (esp_ota_write(ota_handle, buf.data(), static_cast<size_t>(n)) != ESP_OK) {
        write_ok = false;
        break;
      }
      received += static_cast<size_t>(n);
    }

    uint8_t got_sha[32]{};
    mbedtls_sha256_finish(&sha, got_sha);
    mbedtls_sha256_free(&sha);

    if (!header_err.empty()) {
      esp_ota_abort(ota_handle);
      send_encrypted_json(req, snap, path, seq, header_err_code,
                          "{\"ok\":false,\"error\":\"" + header_err + "\"}");
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return;
    }

    if (!header_checked || !write_ok || received != declared_size ||
        !ryvo_pairing::ct_equal(got_sha, expect_sha, 32)) {
      esp_ota_abort(ota_handle);
      send_encrypted_json(req, snap, path, seq, 400, "{\"ok\":false,\"error\":\"sha256_mismatch\"}");
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return;
    }

    const esp_err_t end_err = esp_ota_end(ota_handle);
    if (end_err != ESP_OK) {
      const char *err_str = (end_err == ESP_ERR_OTA_VALIDATE_FAILED)
                                ? "ota_signature_invalid"
                                : "ota_verify_failed";
      send_encrypted_json(req, snap, path, seq, 400,
                          std::string("{\"ok\":false,\"error\":\"") + err_str + "\"}");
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

  struct ManifestState {
    bool checked{false};
    bool avail{false};
    std::string lat_ver;
    std::string title;
    std::string summary;
    std::string rel_url;
    std::string status_override;
  };

  struct ManifestTaskArgs {
    ApiServer *self;
    bool install;
    std::string url;
  };

  void set_ota_status_(const std::string &status, float progress = -1.0f) {
    EntityBindings ent;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      ent = this->ent_;
    }
    if (ent.upd_status != nullptr) ent.upd_status->publish_state(status);
    if (progress >= 0.0f && ent.upd_progress != nullptr) ent.upd_progress->publish_state(progress);
  }

  bool start_manifest_task_(bool install, std::string &err_out) {
    std::string url;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      if (this->ota_task_busy_) {
        err_out = "busy";
        return false;
      }
      if (this->manifest_url_.rfind("https://", 0) != 0) {
        err_out = "invalid_manifest_url";
        return false;
      }
      if (install && this->manifest_.checked && !this->manifest_.avail) {
        err_out = "downgrade_rejected";
        return false;
      }
      url = this->manifest_url_;
      this->ota_task_busy_ = true;
    }
    auto *args = new ManifestTaskArgs{this, install, url};
    if (xTaskCreate(&ApiServer::manifest_task_entry_, "ryvo_ota_chk", 8192, args, 3, nullptr) != pdPASS) {
      delete args;
      std::lock_guard<std::mutex> lock(this->mu_);
      this->ota_task_busy_ = false;
      err_out = "task_failed";
      return false;
    }
    return true;
  }

  static void manifest_task_entry_(void *param) {
    auto *args = static_cast<ManifestTaskArgs *>(param);
    args->self->run_manifest_task_(args->install, args->url);
    delete args;
    vTaskDelete(nullptr);
  }

  void run_manifest_task_(bool install, const std::string &manifest_url) {
    struct BusyGuard {
      ApiServer *self;
      ~BusyGuard() {
        std::lock_guard<std::mutex> lock(self->mu_);
        self->ota_task_busy_ = false;
      }
    } guard{this};

    const std::string cur_ver = current_ryvo_version();
    const std::string expected_proj = current_ryvo_project();

    esp_http_client_config_t cfg{};
    cfg.url = manifest_url.c_str();
    cfg.timeout_ms = 12000;
    cfg.buffer_size = 2048;
    cfg.buffer_size_tx = 1024;
    cfg.max_redirection_count = 5;
    cfg.crt_bundle_attach = esp_crt_bundle_attach;

    esp_http_client_handle_t client = esp_http_client_init(&cfg);
    if (client == nullptr) {
      this->set_ota_status_("Manifest client error");
      return;
    }

    std::string body;
    bool ok = esp_http_client_open(client, 0) == ESP_OK;
    if (ok) {
      const int64_t clen = esp_http_client_fetch_headers(client);
      const int http_code = esp_http_client_get_status_code(client);
      if (http_code != 200 || clen > static_cast<int64_t>(MAX_MANIFEST_BODY)) {
        ok = false;
      } else {
        char tmp[512];
        while (body.size() < MAX_MANIFEST_BODY) {
          const int n = esp_http_client_read(client, tmp, sizeof(tmp));
          if (n < 0) {
            ok = false;
            break;
          }
          if (n == 0) break;
          body.append(tmp, static_cast<size_t>(n));
        }
      }
    }
    esp_http_client_close(client);
    esp_http_client_cleanup(client);

    if (!ok || body.empty()) {
      this->set_ota_status_("Update check failed");
      return;
    }

    std::string m_proj, m_ver, m_path, m_sha, m_title, m_summary, m_url;
    if (!extract_manifest_ota_fields(body, m_proj, m_ver, m_path, m_sha, m_title, m_summary, m_url)) {
      this->set_ota_status_("Invalid manifest");
      return;
    }

    ManifestState st{};
    st.checked = true;
    st.lat_ver = m_ver;
    st.title = m_title;
    st.summary = m_summary;
    st.rel_url = m_url;

    if (m_proj.empty() || m_proj != expected_proj) {
      st.avail = false;
      st.status_override = "Wrong project";
      {
        std::lock_guard<std::mutex> lock(this->mu_);
        this->manifest_ = st;
      }
      this->set_ota_status_("Wrong project");
      return;
    }

    if (!is_newer_semver(m_ver, cur_ver)) {
      st.avail = false;
      st.status_override = (m_ver == cur_ver) ? "Up to date" : "Downgrade blocked";
      {
        std::lock_guard<std::mutex> lock(this->mu_);
        this->manifest_ = st;
      }
      this->set_ota_status_(st.status_override);
      return;
    }

    st.avail = true;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      this->manifest_ = st;
    }
    if (!install) {
      this->set_ota_status_("Update available");
      return;
    }

    const std::string bin_url = resolve_manifest_bin_url(manifest_url, m_path);
    if (bin_url.empty()) {
      this->set_ota_status_("Invalid update URL");
      return;
    }

    this->set_ota_status_("Downloading", 0.0f);
    esp_http_client_config_t dcfg{};
    dcfg.url = bin_url.c_str();
    dcfg.timeout_ms = 20000;
    dcfg.buffer_size = 2048;
    dcfg.buffer_size_tx = 1024;
    dcfg.max_redirection_count = 5;
    dcfg.crt_bundle_attach = esp_crt_bundle_attach;

    esp_http_client_handle_t dl = esp_http_client_init(&dcfg);
    if (dl == nullptr) {
      this->set_ota_status_("Download error");
      return;
    }

    if (esp_http_client_open(dl, 0) != ESP_OK) {
      esp_http_client_cleanup(dl);
      this->set_ota_status_("Download error");
      return;
    }
    const int64_t total_len = esp_http_client_fetch_headers(dl);
    const int dstatus = esp_http_client_get_status_code(dl);
    if (dstatus != 200 || total_len > 2 * 1024 * 1024) {
      esp_http_client_close(dl);
      esp_http_client_cleanup(dl);
      this->set_ota_status_("Download failed");
      return;
    }

    const esp_partition_t *target = esp_ota_get_next_update_partition(nullptr);
    esp_ota_handle_t ota_handle = 0;
    if (target == nullptr || esp_ota_begin(target, OTA_WITH_SEQUENTIAL_WRITES, &ota_handle) != ESP_OK) {
      esp_http_client_close(dl);
      esp_http_client_cleanup(dl);
      this->set_ota_status_("OTA begin failed");
      return;
    }

    mbedtls_sha256_context sha;
    mbedtls_sha256_init(&sha);
    mbedtls_sha256_starts(&sha, 0);

    std::vector<uint8_t> buf(2048);
    std::vector<uint8_t> hdr_probe;
    hdr_probe.reserve(ryvo_ota_meta::APP_HEADER_PROBE_LEN);
    bool header_checked = false;
    int header_err_code = 0;
    std::string header_err;
    size_t received = 0;
    int last_pct = -1;
    bool write_ok = true;

    while (true) {
      const int n = esp_http_client_read(dl, reinterpret_cast<char *>(buf.data()), buf.size());
      if (n < 0) {
        write_ok = false;
        break;
      }
      if (n == 0) break;
      mbedtls_sha256_update(&sha, buf.data(), static_cast<size_t>(n));
      if (!header_checked) {
        const size_t need = std::min(ryvo_ota_meta::APP_HEADER_PROBE_LEN - hdr_probe.size(), static_cast<size_t>(n));
        hdr_probe.insert(hdr_probe.end(), buf.data(), buf.data() + need);
        if (hdr_probe.size() == ryvo_ota_meta::APP_HEADER_PROBE_LEN) {
          header_checked = true;
          if (!ryvo_ota_meta::validate_ryvo_image_meta(hdr_probe.data(), hdr_probe.size(),
                                                       expected_proj, cur_ver, header_err_code, header_err)) {
            write_ok = false;
            break;
          }
        }
      }
      if (esp_ota_write(ota_handle, buf.data(), static_cast<size_t>(n)) != ESP_OK) {
        write_ok = false;
        break;
      }
      received += static_cast<size_t>(n);
      if (total_len > 0) {
        const int pct = static_cast<int>((received * 100u) / static_cast<size_t>(total_len));
        if (pct != last_pct && (pct - last_pct >= 5 || pct == 100)) {
          last_pct = pct;
          this->set_ota_status_("Downloading", static_cast<float>(pct));
        }
      }
    }

    esp_http_client_close(dl);
    esp_http_client_cleanup(dl);

    uint8_t got_sha[32]{};
    mbedtls_sha256_finish(&sha, got_sha);
    mbedtls_sha256_free(&sha);

    if (!header_err.empty()) {
      esp_ota_abort(ota_handle);
      this->set_ota_status_(header_err);
      return;
    }
    if (!header_checked || !write_ok || received == 0) {
      esp_ota_abort(ota_handle);
      this->set_ota_status_("Download failed");
      return;
    }
    if (!m_sha.empty()) {
      uint8_t exp_sha[32]{};
      if (!ryvo_pairing::from_hex(m_sha, exp_sha, 32) || !ryvo_pairing::ct_equal(got_sha, exp_sha, 32)) {
        esp_ota_abort(ota_handle);
        this->set_ota_status_("sha256_mismatch");
        return;
      }
    }
    const esp_err_t end_err = esp_ota_end(ota_handle);
    if (end_err != ESP_OK) {
      this->set_ota_status_(end_err == ESP_ERR_OTA_VALIDATE_FAILED ? "ota_signature_invalid" : "ota_verify_failed");
      return;
    }
    if (esp_ota_set_boot_partition(target) != ESP_OK) {
      this->set_ota_status_("set_boot_failed");
      return;
    }
    this->set_ota_status_("Installing - restarting", 100.0f);
    ryvo_pairing::instance().schedule_reboot(800u);
  }

  std::string build_state_json_() {
    EntityBindings ent;
    RelayLedBindings led;
    ManifestState mst;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      ent = this->ent_;
      led = this->led_;
      mst = this->manifest_;
    }

    std::string out;
    out.reserve(2560);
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
    append_str_field(out, "hostname", ryvo_pairing::hostname() + ".local");
    append_str_field(out, "ap_ssid", ryvo_pairing::ap_ssid());
    out.append(",\"proto_ver\":");
    out.append(std::to_string(RYVO_PROTO_VER));
    append_str_field(out, "min_app_ver", RYVO_MIN_APP_VER);
    const std::string saved_room =
        (ent.room_name != nullptr && !ent.room_name->state.empty())
            ? ent.room_name->state
            : esphome::App.get_friendly_name();
    append_str_field(out, "room_name", saved_room);
    append_str_field(out, "friendly_name", saved_room);
    append_str_field(out, "upd_status", ent.upd_status != nullptr ? ent.upd_status->state : "");
    out.append(",\"upd_progress\":");
    append_num_or_null(out, ent.upd_progress, 0);
    const std::string cur_v = current_ryvo_version();
    const std::string lat_v = mst.checked ? mst.lat_ver
                                          : (ent.fw_update != nullptr ? ent.fw_update->update_info.latest_version : "");
    append_str_field(out, "cur_ver", cur_v);
    append_str_field(out, "fw_ver", cur_v);
    append_str_field(out, "lat_ver", lat_v);
    append_str_field(out, "upd_title", mst.checked ? mst.title
                                                   : (ent.fw_update != nullptr ? ent.fw_update->update_info.title : ""));
    append_str_field(out, "rel_summary", mst.checked ? mst.summary
                                                     : (ent.fw_update != nullptr ? ent.fw_update->update_info.summary : ""));
    append_str_field(out, "rel_url", mst.checked ? mst.rel_url
                                                 : (ent.fw_update != nullptr ? ent.fw_update->update_info.release_url : ""));
    out.append(",\"upd_avail\":");
    append_bool(out, mst.checked ? (mst.avail && is_newer_semver(lat_v, cur_v))
                                 : (ent.fw_update != nullptr &&
                                    ent.fw_update->state == esphome::update::UPDATE_STATE_AVAILABLE &&
                                    is_newer_semver(lat_v, cur_v)));
    if (led.sync != nullptr || led.brightness != nullptr || led.map != nullptr) {
      out.append(",\"relay_led\":{\"sync\":");
      if (led.sync != nullptr && led.sync->has_state()) append_bool(out, led.sync->state);
      else out.append("null");
      out.append(",\"brightness\":");
      if (led.brightness != nullptr && led.brightness->has_state() && !std::isnan(led.brightness->state)) {
        out.append(std::to_string(static_cast<int>(std::lround(led.brightness->state))));
      } else {
        out.append("null");
      }
      out.append(",\"map\":");
      if (led.map != nullptr && led.map->has_state() && !std::isnan(led.map->state)) {
        out.append(std::to_string(static_cast<int>(std::lround(led.map->state))));
      } else {
        out.append("null");
      }
      out.append(",\"on\":[");
      for (int i = 0; i < 8; i++) {
        if (i > 0) out.push_back(',');
        auto *n = led.on_colors[i];
        if (n != nullptr && n->has_state() && !std::isnan(n->state)) {
          out.append(std::to_string(static_cast<int>(std::lround(n->state))));
        } else {
          out.append("null");
        }
      }
      out.append("],\"off\":[");
      for (int i = 0; i < 8; i++) {
        if (i > 0) out.push_back(',');
        auto *n = led.off_colors[i];
        if (n != nullptr && n->has_state() && !std::isnan(n->state)) {
          out.append(std::to_string(static_cast<int>(std::lround(n->state))));
        } else {
          out.append("null");
        }
      }
      out.append("]}");
    } else {
      out.append(",\"relay_led\":null");
    }
    out.append(",\"wifi\":");
    out.append(ryvo_wifi::build_status_json());
    out.push_back('}');
    return out;
  }

  bool registered_{false};
  httpd_handle_t httpd_{nullptr};
  bool ota_task_busy_{false};
  std::string manifest_url_;
  ManifestState manifest_{};
  std::mutex mu_;
  EntityBindings ent_{};
  RelayLedBindings led_{};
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
inline void bind_relay_leds(const RelayLedBindings &lb) { instance().bind_relay_leds(lb); }
inline void set_manifest_url(const std::string &url) { instance().set_manifest_url(url); }
inline void register_early() { instance().register_early(); }
inline void start_server() { instance().start_server(); }
inline void tick() { instance().tick(); }

}  // namespace ryvo_pairing_api

#endif  // USE_ESP32 && RYVO_PAIRED_ONLY
