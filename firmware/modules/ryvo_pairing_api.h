#pragma once
// =====================================================================
// Ryvo paired-only HTTP/SSE/OTA API handler (/ryvo/v1/*, ESP32)
// =====================================================================
// Registered at on_boot priority 600 on WebServerBase (port 80) with NO
// web_server: control page, NO Basic Auth, and NO HTML/CSS/JS assets.
// Every path outside /ryvo/v1/* returns 404 plain text.
// =====================================================================

#if defined(USE_ESP32) && defined(RYVO_PAIRED_ONLY)

#include <algorithm>
#include <cctype>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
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
static constexpr size_t MAX_SSE_CLIENTS = 3;
static constexpr size_t MAX_CMD_QUEUE = 16;
static constexpr uint32_t CMD_WAIT_MS = 600u;
static constexpr uint32_t SSE_HEARTBEAT_MS = 15000u;
static constexpr uint32_t STATE_REFRESH_MS = 1000u;
static constexpr size_t HTTPD_STACK_SIZE_BYTES = 16384u;
static constexpr int MAX_JSON_RECV_TIMEOUTS = 3;
static constexpr uint32_t MAX_JSON_RECV_MS = 15000u;
static constexpr int MAX_OTA_RECV_TIMEOUTS = 12;
static constexpr uint32_t MAX_OTA_RECV_MS = 120000u;
static constexpr int MAX_HTTPS_REDIRECTS = 5;
static constexpr uint32_t OTA_TASK_STACK_BYTES = 16384u;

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

inline bool has_control_chars(const std::string &s) {
  for (unsigned char c : s) {
    if (c < 0x20 || c == 0x7F) return true;
  }
  return false;
}

inline bool has_url_unsafe_chars(const std::string &s) {
  for (unsigned char c : s) {
    if (c <= 0x20 || c == 0x7F) return true;
  }
  return false;
}

inline bool ascii_ieq(const char *a, const char *b) {
  if (a == nullptr || b == nullptr) return false;
  while (*a != '\0' && *b != '\0') {
    if (tolower(static_cast<unsigned char>(*a)) != tolower(static_cast<unsigned char>(*b))) {
      return false;
    }
    a++;
    b++;
  }
  return *a == *b;
}

inline std::string resolve_manifest_bin_url(const std::string &manifest_url, const std::string &path) {
  if (path.empty() || has_url_unsafe_chars(path)) return "";
  if (path.rfind("https://", 0) == 0) return path;
  if (path.rfind("http://", 0) == 0 || path.find("://") != std::string::npos) return "";
  if (path[0] == '/' || path.find("..") != std::string::npos || path.find('\\') != std::string::npos) {
    return "";
  }
  if (manifest_url.rfind("https://", 0) != 0) return "";
  const size_t q = manifest_url.find_first_of("?#");
  const std::string base = (q == std::string::npos) ? manifest_url : manifest_url.substr(0, q);
  const size_t slash = base.rfind('/');
  if (slash == std::string::npos || slash < 8) return "";
  return base.substr(0, slash + 1) + path;
}

inline std::string resolve_redirect_url(const std::string &base_url, const std::string &location) {
  if (location.empty() || has_url_unsafe_chars(location)) return "";
  if (location.rfind("https://", 0) == 0) return location;
  if (location.rfind("http://", 0) == 0 || location.rfind("//", 0) == 0 ||
      location.find("://") != std::string::npos) {
    return "";
  }
  if (base_url.rfind("https://", 0) != 0) return "";
  const size_t auth_end = base_url.find_first_of("/?#", 8);
  const std::string origin = (auth_end == std::string::npos) ? base_url : base_url.substr(0, auth_end);
  if (location[0] == '/') {
    return origin + location;
  }
  const size_t q = base_url.find_first_of("?#");
  const std::string base_clean = (q == std::string::npos) ? base_url : base_url.substr(0, q);
  const size_t slash = base_clean.rfind('/');
  if (slash == std::string::npos || slash < 8) {
    return origin + "/" + location;
  }
  return base_clean.substr(0, slash + 1) + location;
}

inline bool extract_json_object_at(const std::string &s, size_t start, size_t &end_out) {
  if (start >= s.size() || s[start] != '{') return false;
  int depth = 0;
  bool in_str = false;
  for (size_t i = start; i < s.size(); i++) {
    const char c = s[i];
    if (in_str) {
      if (c == '\\') {
        i++;
        continue;
      }
      if (c == '"') in_str = false;
      continue;
    }
    if (c == '"') {
      in_str = true;
    } else if (c == '{') {
      depth++;
    } else if (c == '}') {
      depth--;
      if (depth == 0) {
        end_out = i;
        return true;
      }
    }
  }
  return false;
}

inline bool skip_json_value_at(const std::string &s, size_t start, size_t &next_out) {
  if (start >= s.size()) return false;
  const char first = s[start];
  if (first == '{') {
    size_t end = 0;
    if (!extract_json_object_at(s, start, end)) return false;
    next_out = end + 1;
    return true;
  }
  if (first == '[') {
    int depth = 0;
    bool in_str = false;
    for (size_t i = start; i < s.size(); i++) {
      const char c = s[i];
      if (in_str) {
        if (c == '\\') {
          i++;
          continue;
        }
        if (c == '"') in_str = false;
        continue;
      }
      if (c == '"') in_str = true;
      else if (c == '[') depth++;
      else if (c == ']') {
        depth--;
        if (depth == 0) {
          next_out = i + 1;
          return true;
        }
      }
    }
    return false;
  }
  if (first == '"') {
    for (size_t i = start + 1; i < s.size(); i++) {
      const char c = s[i];
      if (c == '\\') {
        i++;
        continue;
      }
      if (c == '"') {
        next_out = i + 1;
        return true;
      }
    }
    return false;
  }
  size_t i = start;
  while (i < s.size() && s[i] != ',' && s[i] != ']' && s[i] != '}' &&
         s[i] != ' ' && s[i] != '\t' && s[i] != '\r' && s[i] != '\n') {
    i++;
  }
  if (i == start) return false;
  next_out = i;
  return true;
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
  if (json.empty() || json.size() >= MAX_MANIFEST_BODY) return false;

  ryvo_pairing::json_get_string(json, "project_name", proj_out);
  ryvo_pairing::json_get_string(json, "version", ver_out);
  ryvo_pairing::json_get_string(json, "name", title_out);

  size_t builds_pos = 0;
  if (!ryvo_pairing::json_find_value_pos(json, "builds", builds_pos) || json[builds_pos] != '[') {
    return false;
  }

  size_t pos = builds_pos + 1;
  while (ryvo_pairing::json_skip_ws(json, pos)) {
    if (json[pos] == ']') break;
    if (json[pos] == ',') {
      pos++;
      continue;
    }
    if (json[pos] != '{') {
      size_t next = 0;
      if (!skip_json_value_at(json, pos, next)) return false;
      pos = next;
      continue;
    }
    size_t elem_end = 0;
    if (!extract_json_object_at(json, pos, elem_end)) return false;
    const std::string elem = json.substr(pos, elem_end - pos + 1);
    pos = elem_end + 1;

    std::string chip_family;
    if (!ryvo_pairing::json_get_string(elem, "chipFamily", chip_family) || chip_family != "ESP32") {
      continue;
    }
    size_t ota_pos = 0;
    if (!ryvo_pairing::json_find_value_pos(elem, "ota", ota_pos) || elem[ota_pos] != '{') {
      return false;
    }
    size_t ota_end = 0;
    if (!extract_json_object_at(elem, ota_pos, ota_end)) return false;
    const std::string ota_obj = elem.substr(ota_pos, ota_end - ota_pos + 1);

    std::string m_path, m_sha, m_summary, m_rel_url;
    ryvo_pairing::json_get_string(ota_obj, "path", m_path);
    ryvo_pairing::json_get_string(ota_obj, "sha256", m_sha);
    ryvo_pairing::json_get_string(ota_obj, "summary", m_summary);
    ryvo_pairing::json_get_string(ota_obj, "release_url", m_rel_url);

    uint8_t sha_check[32]{};
    if (m_path.empty() || m_sha.size() != 64 || !ryvo_pairing::from_hex(m_sha, sha_check, 32)) {
      return false;
    }
    path_out = std::move(m_path);
    sha256_out = std::move(m_sha);
    summary_out = std::move(m_summary);
    rel_url_out = std::move(m_rel_url);
    return true;
  }
  return false;
}

inline bool is_valid_room_name(const std::string &s) {
  return !s.empty() && s.size() <= 40 && !has_control_chars(s);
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
  int timeouts = 0;
  const uint32_t start_ms = esphome::millis();
  while (got < r->content_len) {
    const int n = httpd_req_recv(r, out.data() + got, r->content_len - got);
    if (n <= 0) {
      if (n == HTTPD_SOCK_ERR_TIMEOUT) {
        timeouts++;
        if (timeouts >= MAX_JSON_RECV_TIMEOUTS ||
            (esphome::millis() - start_ms) >= MAX_JSON_RECV_MS) {
          out.clear();
          return false;
        }
        continue;
      }
      out.clear();
      return false;
    }
    timeouts = 0;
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

inline void send_plain_json(httpd_req_t *req, int code, const std::string &body, bool close_conn = false) {
  httpd_resp_set_status(req, http_status_line(code));
  httpd_resp_set_type(req, "application/json");
  httpd_resp_set_hdr(req, "Accept-Ranges", "none");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  if (close_conn) {
    httpd_resp_set_hdr(req, "Connection", "close");
  }
  httpd_resp_send(req, body.data(), static_cast<ssize_t>(body.size()));
}

inline void send_plain_text(httpd_req_t *req, int code, const char *text) {
  httpd_resp_set_status(req, http_status_line(code));
  httpd_resp_set_type(req, "text/plain");
  httpd_resp_set_hdr(req, "Accept-Ranges", "none");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  httpd_resp_send(req, text, HTTPD_RESP_USE_STRLEN);
}

inline void send_encrypted_json(httpd_req_t *req,
                                const ryvo_pairing::SessionSnapshot &snap,
                                const std::string &path, uint64_t seq, int code,
                                const std::string &plain_json, bool close_conn = false) {
  std::string env;
  if (!ryvo_pairing::PairingManager::encrypt_response(snap, path, seq, code, plain_json, env)) {
    send_plain_json(req, 500, "{\"ok\":false,\"error\":\"encrypt_failed\"}", close_conn);
    return;
  }
  send_plain_json(req, code, env, close_conn);
}

inline bool parse_u64_header(const std::string &s, uint64_t &out) {
  if (s.empty() || s.size() > 20) return false;
  uint64_t v = 0;
  for (char c : s) {
    if (c < '0' || c > '9') return false;
    const uint64_t d = static_cast<uint64_t>(c - '0');
    if (v > (UINT64_MAX - d) / 10u) return false;
    v = v * 10u + d;
  }
  out = v;
  return true;
}

inline void append_num_or_null(std::string &out, esphome::sensor::Sensor *s, int decimals) {
  if (s == nullptr || !s->has_state() || !std::isfinite(s->state)) {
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

inline bool send_chunk_httpd(httpd_handle_t hd, int fd, const char *data, size_t len) {
  char hdr[20];
  const int hlen = snprintf(hdr, sizeof(hdr), "%x\r\n", static_cast<unsigned>(len));
  if (hlen <= 0) return false;
  std::string framed;
  framed.reserve(static_cast<size_t>(hlen) + len + 2);
  framed.append(hdr, static_cast<size_t>(hlen));
  if (len > 0) framed.append(data, len);
  framed.append("\r\n", 2);
  size_t sent = 0;
  while (sent < framed.size()) {
    const int n = httpd_socket_send(hd, fd, framed.data() + sent, framed.size() - sent, 0);
    if (n <= 0) return false;
    sent += static_cast<size_t>(n);
  }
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
    this->refresh_state_cache_(esphome::millis());

    uint16_t port = 80;
    if (esphome::web_server_base::global_web_server_base != nullptr) {
      port = esphome::web_server_base::global_web_server_base->get_port();
    }
    // Start dedicated ESP-IDF httpd directly with a 16 KB task stack instead of
    // ESPHome WebServerBase's 4352-byte stack, which overflows during ECDH / AES-GCM / state replies.
    httpd_config_t config = HTTPD_DEFAULT_CONFIG();
    config.stack_size = HTTPD_STACK_SIZE_BYTES;
    config.server_port = port;
    config.max_open_sockets = 5;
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
    const esp_err_t reg_get = httpd_register_uri_handler(this->httpd_, &h_get);
    const esp_err_t reg_post = httpd_register_uri_handler(this->httpd_, &h_post);
    if (reg_get != ESP_OK || reg_post != ESP_OK) {
      ESP_LOGE(TAG, "Failed to register HTTP URI handlers (get=%s post=%s)",
               esp_err_to_name(reg_get), esp_err_to_name(reg_post));
      httpd_stop(this->httpd_);
      this->httpd_ = nullptr;
      return;
    }
    ESP_LOGI(TAG, "Started paired-only HTTP server on port %u (stack=%u max_open_sockets=%u)",
             static_cast<unsigned>(port), static_cast<unsigned>(config.stack_size),
             static_cast<unsigned>(config.max_open_sockets));
  }

  static void safe_close_with_shutdown_(httpd_handle_t, int sockfd) {
    shutdown(sockfd, SHUT_RD);
    close(sockfd);
  }

  static esp_err_t httpd_dispatch_trampoline_(httpd_req_t *r) {
    auto *self = static_cast<ApiServer *>(r->user_ctx);
    if (self != nullptr) return self->handle_request_(r);
    return ESP_OK;
  }

  esp_err_t handle_request_(httpd_req_t *request) {
    const std::string path = get_req_path(request);
    const auto method = request->method;

    if (path.rfind("/ryvo/v1/", 0) != 0) {
      send_plain_text(request, 404,
                      "Ryvo web control is disabled. Use the paired Ryvo Android app.");
      return ESP_OK;
    }

    if (method == HTTP_POST && path == "/ryvo/v1/pair/start") {
      this->handle_pair_start_(request);
      return ESP_OK;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/pair/wifi") {
      this->handle_pair_wifi_(request);
      return ESP_OK;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/pair/finish") {
      this->handle_pair_finish_(request);
      return ESP_OK;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/auth/hello") {
      this->handle_auth_hello_(request);
      return ESP_OK;
    }
    if (method == HTTP_GET && path == "/ryvo/v1/state") {
      this->handle_get_state_(request, path);
      return ESP_OK;
    }
    if (method == HTTP_GET && path == "/ryvo/v1/events") {
      return this->handle_sse_(request, path);
    }
    if (method == HTTP_POST && path == "/ryvo/v1/cmd") {
      this->handle_cmd_(request, path);
      return ESP_OK;
    }
    if (method == HTTP_GET && path == "/ryvo/v1/pair/devices") {
      this->handle_pair_devices_(request, path);
      return ESP_OK;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/pair/open") {
      this->handle_pair_open_(request, path);
      return ESP_OK;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/pair/revoke") {
      this->handle_pair_revoke_(request, path);
      return ESP_OK;
    }
    if (method == HTTP_POST && path == "/ryvo/v1/update") {
      return this->handle_ota_upload_(request, path);
    }

    send_plain_json(request, 404, "{\"ok\":false,\"error\":\"not_found\"}");
    return ESP_OK;
  }

  void tick() {
    const uint32_t now = esphome::millis();
    bool force_refresh = false;

    // 1. Execute queued commands strictly on the main loop.
    std::vector<PendingCmd> cmds;
    uint64_t batch_max_seq = 0;
    {
      std::lock_guard<std::mutex> lock(this->cmd_mu_);
      if (!this->pending_cmds_.empty()) {
        cmds.swap(this->pending_cmds_);
      }
    }
    if (!cmds.empty()) {
      for (const auto &cmd : cmds) {
        this->execute_cmd_(cmd);
        if (cmd.seq_id > batch_max_seq) batch_max_seq = cmd.seq_id;
      }
      force_refresh = true;
    }

    // 2. Apply queued OTA status/progress updates strictly on the main loop.
    PendingOtaUi ota_ui;
    EntityBindings ent_copy;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      if (this->pending_ota_ui_.dirty) {
        ota_ui = this->pending_ota_ui_;
        this->pending_ota_ui_ = PendingOtaUi{};
        ent_copy = this->ent_;
      }
    }
    if (ota_ui.dirty) {
      if (ota_ui.has_status && ent_copy.upd_status != nullptr) {
        ent_copy.upd_status->publish_state(ota_ui.status);
      }
      if (ota_ui.has_progress && ent_copy.upd_progress != nullptr) {
        ent_copy.upd_progress->publish_state(ota_ui.progress);
      }
      force_refresh = true;
    }

    // 3. Snapshot SSE presence without nesting locks.
    bool has_active_sse = false;
    bool cached_empty = false;
    {
      std::lock_guard<std::mutex> lock(this->sse_mu_);
      for (auto *c : this->sse_clients_) {
        if (c != nullptr && !c->dead) {
          has_active_sse = true;
          break;
        }
      }
    }
    {
      std::lock_guard<std::mutex> lock(this->state_mu_);
      cached_empty = this->cached_state_json_.empty();
    }

    // 4. Refresh mutex-guarded cached state JSON on the main loop.
    bool changed = false;
    std::string state_json;
    if (force_refresh || cached_empty || has_active_sse ||
        (now - this->last_state_refresh_ms_) >= STATE_REFRESH_MS) {
      state_json = this->refresh_state_cache_(now, changed);
    }

    // 5. Notify synchronous handle_cmd_ waiters after cached state reflects their mutations.
    if (batch_max_seq > 0) {
      {
        std::lock_guard<std::mutex> lock(this->cmd_mu_);
        if (batch_max_seq > this->cmd_done_seq_) this->cmd_done_seq_ = batch_max_seq;
      }
      this->cmd_cv_.notify_all();
    }

    if (!has_active_sse) return;

    // 6. Snapshot SSE targets under sse_mu_ so ryvo_pairing::mu_ is never nested under sse_mu_.
    struct SseTarget {
      SseClient *ptr{nullptr};
      uint64_t conn_id{0};
      httpd_handle_t hd{nullptr};
      int fd{-1};
      ryvo_pairing::SessionSnapshot snap{};
      uint32_t last_tx_ms{0};
      uint8_t queued{0};
      bool state_stale{false};
    };
    SseTarget targets[MAX_SSE_CLIENTS]{};
    size_t target_count = 0;
    {
      std::lock_guard<std::mutex> lock(this->sse_mu_);
      for (auto *c : this->sse_clients_) {
        if (c == nullptr || c->dead) continue;
        auto &t = targets[target_count++];
        t.ptr = c;
        t.conn_id = c->conn_id;
        t.hd = c->httpd_handle;
        t.fd = c->fd;
        t.snap = c->snap;
        t.last_tx_ms = c->last_tx_ms;
        t.queued = c->queued;
        t.state_stale = c->state_stale;
      }
    }

    for (size_t i = 0; i < target_count; i++) {
      auto &t = targets[i];
      if (!ryvo_pairing::instance().is_session_alive(t.snap.sid8, t.snap.key_id)) {
        this->mark_sse_dead_and_close_(t.ptr, t.conn_id, t.hd, t.fd);
        ryvo_pairing::wipe(&t.snap, sizeof(t.snap));
        continue;
      }

      const bool want_state = (changed || t.state_stale);
      const bool want_ping = (!want_state && (now - t.last_tx_ms) >= SSE_HEARTBEAT_MS);

      if (want_state) {
        if (t.queued >= 2) {
          std::lock_guard<std::mutex> lock(this->sse_mu_);
          if (this->find_sse_locked_(t.ptr, t.conn_id) != nullptr) {
            t.ptr->state_stale = true;
          }
          ryvo_pairing::wipe(&t.snap, sizeof(t.snap));
          continue;
        }
        if (state_json.empty()) {
          state_json = this->get_cached_state_json_();
        }
        uint64_t sse_seq = 0;
        if (!ryvo_pairing::instance().alloc_sse_seq(t.snap.sid8, t.snap.key_id, sse_seq)) {
          this->mark_sse_dead_and_close_(t.ptr, t.conn_id, t.hd, t.fd);
          ryvo_pairing::wipe(&t.snap, sizeof(t.snap));
          continue;
        }
        std::string frame;
        if (ryvo_pairing::PairingManager::encrypt_sse_event(t.snap, sse_seq, state_json, frame)) {
          this->queue_sse_payload_(t.ptr, t.conn_id, t.hd, t.fd, std::move(frame), now, true);
        }
      } else if (want_ping && t.queued < 2) {
        static const char kPing[] = ": ping\n\n";
        this->queue_sse_payload_(t.ptr, t.conn_id, t.hd, t.fd,
                                 std::string(kPing, sizeof(kPing) - 1), now, false);
      }
      ryvo_pairing::wipe(&t.snap, sizeof(t.snap));
    }
  }

  void close_revoked(uint8_t key_id) {
    struct CloseTarget {
      httpd_handle_t hd{nullptr};
      int fd{-1};
    };
    CloseTarget to_close[MAX_SSE_CLIENTS]{};
    size_t count = 0;
    {
      std::lock_guard<std::mutex> lock(this->sse_mu_);
      for (auto *c : this->sse_clients_) {
        if (c == nullptr) continue;
        if (key_id == 0 || c->snap.key_id == key_id) {
          c->dead = true;
          if (c->httpd_handle != nullptr && c->fd >= 0) {
            to_close[count++] = {c->httpd_handle, c->fd};
          }
        }
      }
    }
    for (size_t i = 0; i < count; i++) {
      httpd_sess_trigger_close(to_close[i].hd, to_close[i].fd);
    }
  }

  static void on_revoked_trampoline_(uint8_t key_id);

 private:
  struct BusyGuard {
    ApiServer *self;
    ~BusyGuard() {
      std::lock_guard<std::mutex> lock(self->mu_);
      self->ota_task_busy_ = false;
    }
  };

  struct SseClient {
    ApiServer *owner{nullptr};
    httpd_handle_t httpd_handle{nullptr};
    int fd{-1};
    uint64_t conn_id{0};
    ryvo_pairing::SessionSnapshot snap{};
    uint32_t last_tx_ms{0};
    uint8_t queued{0};
    bool state_stale{false};
    bool dead{false};
  };

  struct SseWork {
    ApiServer *owner{nullptr};
    SseClient *client{nullptr};
    uint64_t conn_id{0};
    httpd_handle_t hd{nullptr};
    int fd{-1};
    std::string payload;
  };

  struct PendingOtaUi {
    bool dirty{false};
    bool has_status{false};
    std::string status;
    bool has_progress{false};
    float progress{0.0f};
  };

  enum class CmdOp : uint8_t {
    SET_RELAY,
    ALL_OFF,
    SET_AUTO_MODE,
    SET_FAN_TEMP,
    SET_MOTION_TIMEOUT,
    TIMER_CMD,
    TIMER_CANCEL_ALL,
    ROUTINE_SET,
    ROUTINE_RUN,
    ROUTINE_STOP,
    ROUTINE_QUEUE_CANCEL,
    SAVE_SWITCHES,
    SET_RELAY_LED_SYNC,
    SET_RELAY_LED_BRIGHTNESS,
    SET_RELAY_LED_MAP,
    SET_RELAY_LED_COLOR,
    SET_ROOM_NAME,
  };

  struct PendingCmd {
    CmdOp op{CmdOp::ALL_OFF};
    uint64_t seq_id{0};
    int32_t idx{0};
    int32_t int_val{0};
    bool flag{false};
    bool flag2{false};
    float float_val{0.0f};
    std::string str_val;
  };

  struct RedirectCtx {
    std::string location;
  };

  static esp_err_t redirect_header_cb_(esp_http_client_event_t *evt) {
    if (evt != nullptr && evt->event_id == HTTP_EVENT_ON_HEADER && evt->user_data != nullptr &&
        evt->header_key != nullptr && evt->header_value != nullptr &&
        ascii_ieq(evt->header_key, "Location")) {
      auto *ctx = static_cast<RedirectCtx *>(evt->user_data);
      if (strlen(evt->header_value) <= 2048) {
        ctx->location = evt->header_value;
      }
    }
    return ESP_OK;
  }

  static bool open_https_following_redirects_(const std::string &initial_url, int timeout_ms,
                                              esp_http_client_handle_t &client_out,
                                              int64_t &content_len_out, int &status_out,
                                              std::string &final_url_out) {
    client_out = nullptr;
    content_len_out = -1;
    status_out = 0;
    final_url_out.clear();

    std::string url = initial_url;
    RedirectCtx rctx{};
    for (int hop = 0; hop <= MAX_HTTPS_REDIRECTS; hop++) {
      if (url.rfind("https://", 0) != 0 || has_url_unsafe_chars(url)) {
        return false;
      }
      rctx.location.clear();

      esp_http_client_config_t cfg{};
      cfg.url = url.c_str();
      cfg.timeout_ms = timeout_ms;
      cfg.buffer_size = 4096;
      cfg.buffer_size_tx = 2048;
      cfg.disable_auto_redirect = true;
      cfg.max_redirection_count = 0;
      cfg.crt_bundle_attach = esp_crt_bundle_attach;
      cfg.event_handler = &ApiServer::redirect_header_cb_;
      cfg.user_data = &rctx;

      esp_http_client_handle_t c = esp_http_client_init(&cfg);
      if (c == nullptr) return false;
      if (esp_http_client_open(c, 0) != ESP_OK) {
        esp_http_client_cleanup(c);
        return false;
      }
      const int64_t clen = esp_http_client_fetch_headers(c);
      const int code = esp_http_client_get_status_code(c);
      if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
        esp_http_client_close(c);
        esp_http_client_cleanup(c);
        if (hop == MAX_HTTPS_REDIRECTS || rctx.location.empty()) return false;
        std::string next = resolve_redirect_url(url, rctx.location);
        if (next.empty() || next.rfind("https://", 0) != 0) return false;
        url = std::move(next);
        continue;
      }
      client_out = c;
      content_len_out = clen;
      status_out = code;
      final_url_out = std::move(url);
      return true;
    }
    return false;
  }

  SseClient *find_sse_locked_(SseClient *ptr, uint64_t conn_id) {
    for (auto *slot : this->sse_clients_) {
      if (slot == ptr && slot != nullptr && slot->conn_id == conn_id) return slot;
    }
    return nullptr;
  }

  void mark_sse_dead_and_close_(SseClient *ptr, uint64_t conn_id, httpd_handle_t hd, int fd) {
    bool should_close = false;
    {
      std::lock_guard<std::mutex> lock(this->sse_mu_);
      SseClient *c = this->find_sse_locked_(ptr, conn_id);
      if (c != nullptr) {
        c->dead = true;
        should_close = (hd != nullptr && fd >= 0);
      }
    }
    if (should_close) {
      httpd_sess_trigger_close(hd, fd);
    }
  }

  void queue_sse_payload_(SseClient *ptr, uint64_t conn_id, httpd_handle_t hd, int fd,
                          std::string &&payload, uint32_t now, bool is_state) {
    if (hd == nullptr || fd < 0) return;
    auto *w = new SseWork{this, ptr, conn_id, hd, fd, std::move(payload)};
    {
      std::lock_guard<std::mutex> lock(this->sse_mu_);
      SseClient *c = this->find_sse_locked_(ptr, conn_id);
      if (c == nullptr || c->dead || c->queued >= 2) {
        delete w;
        return;
      }
      c->queued++;
      c->last_tx_ms = now;
      if (is_state) c->state_stale = false;
    }
    if (httpd_queue_work(hd, &ApiServer::sse_work_cb_, w) != ESP_OK) {
      {
        std::lock_guard<std::mutex> lock(this->sse_mu_);
        SseClient *c = this->find_sse_locked_(ptr, conn_id);
        if (c != nullptr) {
          if (c->queued > 0) c->queued--;
          c->dead = true;
        }
      }
      delete w;
      httpd_sess_trigger_close(hd, fd);
    }
  }

  static void sse_work_cb_(void *arg) {
    std::unique_ptr<SseWork> w(static_cast<SseWork *>(arg));
    if (w == nullptr || w->owner == nullptr || w->hd == nullptr || w->fd < 0) return;
    ApiServer *self = w->owner;
    const bool ctx_ok = (httpd_sess_get_ctx(w->hd, w->fd) == w->client);
    bool alive = false;
    {
      std::lock_guard<std::mutex> lock(self->sse_mu_);
      SseClient *c = self->find_sse_locked_(w->client, w->conn_id);
      if (c != nullptr) {
        if (c->queued > 0) c->queued--;
        alive = ctx_ok && !c->dead;
      }
    }
    if (!alive) return;
    if (!send_chunk_httpd(w->hd, w->fd, w->payload.data(), w->payload.size())) {
      self->mark_sse_dead_and_close_(w->client, w->conn_id, w->hd, w->fd);
    }
  }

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

  std::string refresh_state_cache_(uint32_t now) {
    bool unused_changed = false;
    return this->refresh_state_cache_(now, unused_changed);
  }

  std::string refresh_state_cache_(uint32_t now, bool &changed_out) {
    std::string state_json = this->build_state_json_();
    const uint32_t hash = ryvo_pairing::crc32_calc(
        reinterpret_cast<const uint8_t *>(state_json.data()), state_json.size());
    changed_out = (hash != this->last_state_hash_);
    this->last_state_hash_ = hash;
    this->last_state_refresh_ms_ = now;
    {
      std::lock_guard<std::mutex> lock(this->state_mu_);
      this->cached_state_json_ = state_json;
    }
    return state_json;
  }

  std::string get_cached_state_json_() {
    std::lock_guard<std::mutex> lock(this->state_mu_);
    return this->cached_state_json_.empty() ? std::string("{}") : this->cached_state_json_;
  }

  int enqueue_and_wait_cmd_(PendingCmd &cmd) {
    uint64_t my_seq = 0;
    {
      std::lock_guard<std::mutex> lock(this->cmd_mu_);
      if (this->pending_cmds_.size() >= MAX_CMD_QUEUE) {
        return 503;
      }
      my_seq = ++this->next_cmd_seq_;
      cmd.seq_id = my_seq;
      this->pending_cmds_.push_back(std::move(cmd));
    }
    std::unique_lock<std::mutex> lock(this->cmd_mu_);
    const bool done = this->cmd_cv_.wait_for(
        lock, std::chrono::milliseconds(CMD_WAIT_MS),
        [this, my_seq]() { return this->cmd_done_seq_ >= my_seq; });
    return done ? 200 : 202;
  }

  void execute_cmd_(const PendingCmd &cmd) {
    EntityBindings ent;
    RelayLedBindings led;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      ent = this->ent_;
      led = this->led_;
    }
    switch (cmd.op) {
      case CmdOp::SET_RELAY:
        if (cmd.idx >= 0 && cmd.idx < 8 && ent.relays[cmd.idx] != nullptr) {
          if (cmd.flag) ent.relays[cmd.idx]->turn_on();
          else ent.relays[cmd.idx]->turn_off();
        }
        break;
      case CmdOp::ALL_OFF:
        if (ent.routine_stop != nullptr) ent.routine_stop->press();
        for (int i = 0; i < 8; i++) {
          if (ent.relays[i] != nullptr) ent.relays[i]->turn_off();
        }
        break;
      case CmdOp::SET_AUTO_MODE:
        if (ent.auto_mode != nullptr) {
          if (cmd.flag) ent.auto_mode->turn_on();
          else ent.auto_mode->turn_off();
        }
        break;
      case CmdOp::SET_FAN_TEMP:
        if (ent.fan_temp_threshold != nullptr) {
          ent.fan_temp_threshold->make_call().set_value(cmd.float_val).perform();
        }
        break;
      case CmdOp::SET_MOTION_TIMEOUT:
        if (ent.motion_light_timeout != nullptr) {
          ent.motion_light_timeout->make_call().set_value(cmd.float_val).perform();
        }
        break;
      case CmdOp::TIMER_CMD:
        if (ent.timer_command != nullptr) {
          ent.timer_command->make_call().set_value(cmd.str_val).perform();
        }
        break;
      case CmdOp::TIMER_CANCEL_ALL:
        if (ent.timer_cancel_all != nullptr) ent.timer_cancel_all->press();
        break;
      case CmdOp::ROUTINE_SET:
        if (cmd.idx >= 0 && cmd.idx < 6 && ent.routine_slots[cmd.idx] != nullptr) {
          ent.routine_slots[cmd.idx]->make_call().set_value(cmd.str_val).perform();
        }
        break;
      case CmdOp::ROUTINE_RUN:
        if (cmd.idx >= 0 && cmd.idx < 6 && ent.routine_runs[cmd.idx] != nullptr) {
          ent.routine_runs[cmd.idx]->press();
        }
        break;
      case CmdOp::ROUTINE_STOP:
        if (ent.routine_stop != nullptr) ent.routine_stop->press();
        break;
      case CmdOp::ROUTINE_QUEUE_CANCEL:
        if (ent.routine_queue_cancel != nullptr) ent.routine_queue_cancel->press();
        break;
      case CmdOp::SAVE_SWITCHES:
        if (cmd.flag && ent.switch_names != nullptr) {
          ent.switch_names->make_call().set_value(cmd.str_val).perform();
        }
        if (cmd.flag2 && ent.hidden_switches != nullptr) {
          ent.hidden_switches->make_call().set_value(static_cast<float>(cmd.int_val)).perform();
        }
        break;
      case CmdOp::SET_RELAY_LED_SYNC:
        if (led.sync != nullptr) {
          if (cmd.flag) led.sync->turn_on();
          else led.sync->turn_off();
        }
        break;
      case CmdOp::SET_RELAY_LED_BRIGHTNESS:
        if (led.brightness != nullptr) {
          led.brightness->make_call().set_value(cmd.float_val).perform();
        }
        break;
      case CmdOp::SET_RELAY_LED_MAP:
        if (led.map != nullptr) {
          led.map->make_call().set_value(static_cast<float>(cmd.int_val)).perform();
        }
        break;
      case CmdOp::SET_RELAY_LED_COLOR:
        if (cmd.idx >= 0 && cmd.idx < 8) {
          auto *num = cmd.flag ? led.on_colors[cmd.idx] : led.off_colors[cmd.idx];
          if (num != nullptr) num->make_call().set_value(static_cast<float>(cmd.int_val)).perform();
        }
        break;
      case CmdOp::SET_ROOM_NAME:
        if (ent.room_name != nullptr) {
          ent.room_name->make_call().set_value(cmd.str_val).perform();
        }
        break;
    }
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
    if (!ryvo_pairing::json_get_int(body, "key_id", key_id) ||
        key_id < 1 || key_id > static_cast<int64_t>(ryvo_pairing::MAX_PHONE_SLOTS)) {
      send_plain_json(req, 400, "{\"ok\":false,\"error\":\"invalid_key_id\"}");
      return;
    }
    std::string c_nonce;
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
    send_encrypted_json(req, snap, path, seq, 200, this->get_cached_state_json_());
    ryvo_pairing::wipe(&snap, sizeof(snap));
  }

  esp_err_t handle_sse_(httpd_req_t *req, const std::string &path) {
    ryvo_pairing::SessionSnapshot snap{};
    uint64_t seq = 0;
    if (!this->verify_get_(req, path, snap, seq)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return ESP_OK;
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
      return ESP_OK;
    }

    uint64_t init_seq = 0;
    if (!ryvo_pairing::instance().alloc_sse_seq(snap.sid8, snap.key_id, init_seq)) {
      ryvo_pairing::wipe(&snap, sizeof(snap));
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}");
      return ESP_OK;
    }

    std::string initial_frame;
    if (!ryvo_pairing::PairingManager::encrypt_sse_event(
            snap, init_seq, this->get_cached_state_json_(), initial_frame)) {
      ryvo_pairing::wipe(&snap, sizeof(snap));
      send_plain_json(req, 500, "{\"ok\":false,\"error\":\"encrypt_failed\"}");
      return ESP_OK;
    }

    httpd_resp_set_type(req, "text/event-stream");
    httpd_resp_set_hdr(req, "Cache-Control", "no-store");
    httpd_resp_set_hdr(req, "Connection", "keep-alive");

    if (httpd_resp_send_chunk(req, initial_frame.data(), initial_frame.size()) != ESP_OK) {
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return ESP_FAIL;
    }

    auto *client = new SseClient();
    client->owner = this;
    client->httpd_handle = req->handle;
    client->fd = httpd_req_to_sockfd(req);
    client->snap = snap;
    client->last_tx_ms = esphome::millis();
    ryvo_pairing::wipe(&snap, sizeof(snap));

    {
      std::lock_guard<std::mutex> lock(this->sse_mu_);
      int reg_idx = -1;
      for (size_t i = 0; i < MAX_SSE_CLIENTS; i++) {
        if (this->sse_clients_[i] == nullptr || this->sse_clients_[i]->dead) {
          reg_idx = static_cast<int>(i);
          break;
        }
      }
      if (reg_idx < 0) {
        ryvo_pairing::wipe(&client->snap, sizeof(client->snap));
        delete client;
        return ESP_FAIL;
      }
      client->conn_id = ++this->next_sse_conn_id_;
      this->sse_clients_[reg_idx] = client;
    }
    req->sess_ctx = client;
    req->free_ctx = &ApiServer::sse_free_ctx_;
    return ESP_OK;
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
    const bool got_id = ryvo_pairing::json_get_int(pt, "key_id", target_id);
    ryvo_pairing::wipe(pt.data(), pt.size());
    if (!got_id || target_id < 1 || target_id > static_cast<int64_t>(ryvo_pairing::MAX_PHONE_SLOTS)) {
      send_encrypted_json(req, snap, path, seq, 400, "{\"ok\":false,\"error\":\"invalid_key_id\"}");
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return;
    }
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
    bool need_enqueue = false;
    PendingCmd cmd{};

    if (op == "set_relay") {
      int64_t ch = 0;
      bool state = false;
      if (!ryvo_pairing::json_get_int(pt, "ch", ch) || !ryvo_pairing::json_get_bool(pt, "state", state) ||
          ch < 1 || ch > 8 || ent.relays[ch - 1] == nullptr) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_channel\"}";
      } else {
        cmd.op = CmdOp::SET_RELAY;
        cmd.idx = static_cast<int32_t>(ch - 1);
        cmd.flag = state;
        need_enqueue = true;
      }
    } else if (op == "all_off") {
      cmd.op = CmdOp::ALL_OFF;
      need_enqueue = true;
    } else if (op == "set_auto_mode") {
      bool state = false;
      if (!ryvo_pairing::json_get_bool(pt, "state", state) || ent.auto_mode == nullptr) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_state\"}";
      } else {
        cmd.op = CmdOp::SET_AUTO_MODE;
        cmd.flag = state;
        need_enqueue = true;
      }
    } else if (op == "set_threshold") {
      std::string which;
      double val = 0;
      if (!ryvo_pairing::json_get_string(pt, "which", which) ||
          !ryvo_pairing::json_get_double(pt, "value", val) || !std::isfinite(val)) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_params\"}";
      } else if (which == "fan_temp" && ent.fan_temp_threshold != nullptr) {
        cmd.op = CmdOp::SET_FAN_TEMP;
        cmd.float_val = static_cast<float>(val);
        need_enqueue = true;
      } else if (which == "motion_timeout" && ent.motion_light_timeout != nullptr) {
        cmd.op = CmdOp::SET_MOTION_TIMEOUT;
        cmd.float_val = static_cast<float>(val);
        need_enqueue = true;
      } else {
        code = 400;
        res = "{\"ok\":false,\"error\":\"unknown_threshold\"}";
      }
    } else if (op == "timer_cmd") {
      std::string tcmd;
      if (!ryvo_pairing::json_get_string(pt, "cmd", tcmd) || ent.timer_command == nullptr) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_timer_cmd\"}";
      } else {
        cmd.op = CmdOp::TIMER_CMD;
        cmd.str_val = std::move(tcmd);
        need_enqueue = true;
      }
    } else if (op == "timer_cancel_all") {
      cmd.op = CmdOp::TIMER_CANCEL_ALL;
      need_enqueue = true;
    } else if (op == "routine_set") {
      int64_t slot = 0;
      std::string val;
      if (!ryvo_pairing::json_get_int(pt, "slot", slot) || slot < 1 || slot > 6 ||
          !ryvo_pairing::json_get_string(pt, "value", val) || val.size() > 255 ||
          has_control_chars(val) || ent.routine_slots[slot - 1] == nullptr) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_routine\"}";
      } else {
        cmd.op = CmdOp::ROUTINE_SET;
        cmd.idx = static_cast<int32_t>(slot - 1);
        cmd.str_val = std::move(val);
        need_enqueue = true;
      }
    } else if (op == "routine_run") {
      int64_t slot = 0;
      if (!ryvo_pairing::json_get_int(pt, "slot", slot) || slot < 1 || slot > 6 ||
          ent.routine_runs[slot - 1] == nullptr) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_slot\"}";
      } else {
        cmd.op = CmdOp::ROUTINE_RUN;
        cmd.idx = static_cast<int32_t>(slot - 1);
        need_enqueue = true;
      }
    } else if (op == "routine_stop") {
      cmd.op = CmdOp::ROUTINE_STOP;
      need_enqueue = true;
    } else if (op == "routine_queue_cancel") {
      cmd.op = CmdOp::ROUTINE_QUEUE_CANCEL;
      need_enqueue = true;
    } else if (op == "save_switches") {
      std::string names;
      int64_t hidden = -1;
      const bool has_names = ryvo_pairing::json_get_string(pt, "names", names);
      const bool has_hidden = ryvo_pairing::json_get_int(pt, "hidden", hidden);
      if (!has_names && !has_hidden) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"missing_switch_fields\"}";
      } else if (has_hidden && (hidden < 0 || hidden > 255 || ent.hidden_switches == nullptr)) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_hidden_mask\"}";
      } else if (has_names && (ent.switch_names == nullptr || names.size() > 200 || has_control_chars(names))) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_switch_names\"}";
      } else {
        cmd.op = CmdOp::SAVE_SWITCHES;
        cmd.flag = has_names;
        cmd.flag2 = has_hidden;
        cmd.str_val = std::move(names);
        cmd.int_val = static_cast<int32_t>(hidden);
        need_enqueue = true;
      }
    } else if (op == "set_relay_led_sync") {
      bool state = false;
      if (!ryvo_pairing::json_get_bool(pt, "state", state) || led.sync == nullptr) {
        code = led.sync == nullptr ? 404 : 400;
        res = led.sync == nullptr ? "{\"ok\":false,\"error\":\"relay_led_unavailable\"}"
                                  : "{\"ok\":false,\"error\":\"invalid_state\"}";
      } else {
        cmd.op = CmdOp::SET_RELAY_LED_SYNC;
        cmd.flag = state;
        need_enqueue = true;
      }
    } else if (op == "set_relay_led_brightness") {
      double val = 0;
      if (led.brightness == nullptr) {
        code = 404;
        res = "{\"ok\":false,\"error\":\"relay_led_unavailable\"}";
      } else if (!ryvo_pairing::json_get_double(pt, "value", val) || !std::isfinite(val) || val < 0 || val > 100) {
        code = 400;
        res = "{\"ok\":false,\"error\":\"invalid_brightness\"}";
      } else {
        cmd.op = CmdOp::SET_RELAY_LED_BRIGHTNESS;
        cmd.float_val = static_cast<float>(val);
        need_enqueue = true;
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
        cmd.op = CmdOp::SET_RELAY_LED_MAP;
        cmd.int_val = static_cast<int32_t>(mask);
        need_enqueue = true;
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
          cmd.op = CmdOp::SET_RELAY_LED_COLOR;
          cmd.idx = static_cast<int32_t>(ch - 1);
          cmd.flag = on;
          cmd.int_val = static_cast<int32_t>(rgb);
          need_enqueue = true;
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
        cmd.op = CmdOp::SET_ROOM_NAME;
        cmd.str_val = std::move(name);
        need_enqueue = true;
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

    if (need_enqueue) {
      const int enq_code = this->enqueue_and_wait_cmd_(cmd);
      if (enq_code == 503) {
        code = 503;
        res = "{\"ok\":false,\"error\":\"queue_full\"}";
      } else if (enq_code == 202) {
        code = 202;
        res = "{\"ok\":true,\"queued\":true}";
      } else {
        code = 200;
        res = "{\"ok\":true}";
      }
    }

    send_encrypted_json(req, snap, path, seq, code, res);
    ryvo_pairing::wipe(&snap, sizeof(snap));
  }

  esp_err_t handle_ota_upload_(httpd_req_t *req, const std::string &path) {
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
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}", true);
      return ESP_FAIL;
    }

    const std::string signed_msg = "U\n" + path + "\n" + sid_h + "\n" + seq_h + "\n" + sha_h + "\n" + size_h;
    ryvo_pairing::SessionSnapshot snap{};
    if (!ryvo_pairing::instance().verify_hmac_request(sid_h, seq, sig_h, signed_msg, snap)) {
      send_plain_json(req, 401, "{\"ok\":false,\"error\":\"unauthorized\"}", true);
      return ESP_FAIL;
    }

    {
      std::lock_guard<std::mutex> lock(this->mu_);
      if (this->ota_task_busy_) {
        send_encrypted_json(req, snap, path, seq, 409, "{\"ok\":false,\"error\":\"busy\"}", true);
        ryvo_pairing::wipe(&snap, sizeof(snap));
        return ESP_FAIL;
      }
      this->ota_task_busy_ = true;
    }
    BusyGuard guard{this};

    const esp_partition_t *target = esp_ota_get_next_update_partition(nullptr);
    if (target == nullptr) {
      send_encrypted_json(req, snap, path, seq, 500, "{\"ok\":false,\"error\":\"ota_begin_failed\"}", true);
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return ESP_FAIL;
    }

    httpd_req_t *r = req;
    if (declared_size < ryvo_ota_meta::APP_HEADER_PROBE_LEN ||
        declared_size != r->content_len || declared_size > target->size) {
      send_encrypted_json(req, snap, path, seq, 400, "{\"ok\":false,\"error\":\"invalid_size\"}", true);
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return ESP_FAIL;
    }

    const std::string cur_ver = current_ryvo_version();
    const std::string expected_project = current_ryvo_project();

    esp_ota_handle_t ota_handle = 0;
    if (esp_ota_begin(target, OTA_WITH_SEQUENTIAL_WRITES, &ota_handle) != ESP_OK) {
      send_encrypted_json(req, snap, path, seq, 500, "{\"ok\":false,\"error\":\"ota_begin_failed\"}", true);
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return ESP_FAIL;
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
    bool timed_out = false;
    int timeouts = 0;
    const uint32_t start_ms = esphome::millis();

    while (received < r->content_len) {
      const size_t want = std::min(buf.size(), r->content_len - received);
      const int n = httpd_req_recv(r, reinterpret_cast<char *>(buf.data()), want);
      if (n <= 0) {
        if (n == HTTPD_SOCK_ERR_TIMEOUT) {
          timeouts++;
          if (timeouts >= MAX_OTA_RECV_TIMEOUTS ||
              (esphome::millis() - start_ms) >= MAX_OTA_RECV_MS) {
            timed_out = true;
            write_ok = false;
            break;
          }
          continue;
        }
        write_ok = false;
        break;
      }
      timeouts = 0;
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
                          "{\"ok\":false,\"error\":\"" + header_err + "\"}", true);
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return ESP_FAIL;
    }

    if (timed_out) {
      esp_ota_abort(ota_handle);
      send_encrypted_json(req, snap, path, seq, 400, "{\"ok\":false,\"error\":\"timeout\"}", true);
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return ESP_FAIL;
    }

    if (!write_ok) {
      esp_ota_abort(ota_handle);
      send_encrypted_json(req, snap, path, seq, 500, "{\"ok\":false,\"error\":\"write_failed\"}", true);
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return ESP_FAIL;
    }

    if (!header_checked || received != declared_size ||
        !ryvo_pairing::ct_equal(got_sha, expect_sha, 32)) {
      esp_ota_abort(ota_handle);
      send_encrypted_json(req, snap, path, seq, 400, "{\"ok\":false,\"error\":\"sha256_mismatch\"}", true);
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return ESP_FAIL;
    }

    const esp_err_t end_err = esp_ota_end(ota_handle);
    if (end_err != ESP_OK) {
      const char *err_str = (end_err == ESP_ERR_OTA_VALIDATE_FAILED)
                                ? "ota_signature_invalid"
                                : "ota_verify_failed";
      send_encrypted_json(req, snap, path, seq, 400,
                          std::string("{\"ok\":false,\"error\":\"") + err_str + "\"}", true);
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return ESP_FAIL;
    }

    if (esp_ota_set_boot_partition(target) != ESP_OK) {
      send_encrypted_json(req, snap, path, seq, 500, "{\"ok\":false,\"error\":\"set_boot_failed\"}", true);
      ryvo_pairing::wipe(&snap, sizeof(snap));
      return ESP_FAIL;
    }

    send_encrypted_json(req, snap, path, seq, 200, "{\"ok\":true,\"restarting\":true}");
    ryvo_pairing::wipe(&snap, sizeof(snap));
    ryvo_pairing::instance().schedule_reboot(800u);
    return ESP_OK;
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
    std::lock_guard<std::mutex> lock(this->mu_);
    this->pending_ota_ui_.dirty = true;
    this->pending_ota_ui_.has_status = true;
    this->pending_ota_ui_.status = status;
    if (progress >= 0.0f) {
      this->pending_ota_ui_.has_progress = true;
      this->pending_ota_ui_.progress = progress;
    }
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
    if (xTaskCreate(&ApiServer::manifest_task_entry_, "ryvo_ota_chk",
                    OTA_TASK_STACK_BYTES, args, 3, nullptr) != pdPASS) {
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
    BusyGuard guard{this};

    const std::string cur_ver = current_ryvo_version();
    const std::string expected_proj = current_ryvo_project();

    esp_http_client_handle_t client = nullptr;
    int64_t clen = -1;
    int http_code = 0;
    std::string final_manifest_url;
    if (!open_https_following_redirects_(manifest_url, 12000, client, clen, http_code, final_manifest_url)) {
      this->set_ota_status_("Update check failed");
      return;
    }

    std::string body;
    bool ok = (http_code == 200) &&
              (clen >= 0 || esp_http_client_is_chunked_response(client)) &&
              (clen < static_cast<int64_t>(MAX_MANIFEST_BODY));
    if (ok) {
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
      if (body.size() >= MAX_MANIFEST_BODY) ok = false;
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

    const esp_partition_t *target = esp_ota_get_next_update_partition(nullptr);
    if (target == nullptr) {
      this->set_ota_status_("OTA begin failed");
      return;
    }

    this->set_ota_status_("Downloading", 0.0f);
    esp_http_client_handle_t dl = nullptr;
    int64_t total_len = -1;
    int dstatus = 0;
    std::string final_bin_url;
    if (!open_https_following_redirects_(bin_url, 20000, dl, total_len, dstatus, final_bin_url)) {
      this->set_ota_status_("Download error");
      return;
    }

    const bool bad_len = (total_len < 0 && !esp_http_client_is_chunked_response(dl)) ||
                         (total_len > 0 &&
                          (total_len < static_cast<int64_t>(ryvo_ota_meta::APP_HEADER_PROBE_LEN) ||
                           total_len > static_cast<int64_t>(target->size)));
    if (dstatus != 200 || bad_len) {
      esp_http_client_close(dl);
      esp_http_client_cleanup(dl);
      this->set_ota_status_("Download failed");
      return;
    }

    esp_ota_handle_t ota_handle = 0;
    if (esp_ota_begin(target, OTA_WITH_SEQUENTIAL_WRITES, &ota_handle) != ESP_OK) {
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
      if (received + static_cast<size_t>(n) > target->size) {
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
    if (!header_checked || !write_ok || received == 0 ||
        (total_len > 0 && received != static_cast<size_t>(total_len))) {
      esp_ota_abort(ota_handle);
      this->set_ota_status_("Download failed");
      return;
    }
    uint8_t exp_sha[32]{};
    if (!ryvo_pairing::from_hex(m_sha, exp_sha, 32) || !ryvo_pairing::ct_equal(got_sha, exp_sha, 32)) {
      esp_ota_abort(ota_handle);
      this->set_ota_status_("sha256_mismatch");
      return;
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
    if (ent.fan_temp_threshold != nullptr && std::isfinite(ent.fan_temp_threshold->state)) {
      char b[24];
      snprintf(b, sizeof(b), "%.1f", ent.fan_temp_threshold->state);
      out.append(b);
    } else {
      out.append("28.0");
    }
    out.append(",\"motion_light_timeout\":");
    if (ent.motion_light_timeout != nullptr && std::isfinite(ent.motion_light_timeout->state)) {
      char b[24];
      snprintf(b, sizeof(b), "%.0f", ent.motion_light_timeout->state);
      out.append(b);
    } else {
      out.append("60");
    }
    out.append(",\"hidden_switches\":");
    if (ent.hidden_switches != nullptr && std::isfinite(ent.hidden_switches->state)) {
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
      if (led.brightness != nullptr && led.brightness->has_state() && std::isfinite(led.brightness->state)) {
        out.append(std::to_string(static_cast<int>(std::lround(led.brightness->state))));
      } else {
        out.append("null");
      }
      out.append(",\"map\":");
      if (led.map != nullptr && led.map->has_state() && std::isfinite(led.map->state)) {
        out.append(std::to_string(static_cast<int>(std::lround(led.map->state))));
      } else {
        out.append("null");
      }
      out.append(",\"on\":[");
      for (int i = 0; i < 8; i++) {
        if (i > 0) out.push_back(',');
        auto *n = led.on_colors[i];
        if (n != nullptr && n->has_state() && std::isfinite(n->state)) {
          out.append(std::to_string(static_cast<int>(std::lround(n->state))));
        } else {
          out.append("null");
        }
      }
      out.append("],\"off\":[");
      for (int i = 0; i < 8; i++) {
        if (i > 0) out.push_back(',');
        auto *n = led.off_colors[i];
        if (n != nullptr && n->has_state() && std::isfinite(n->state)) {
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
  PendingOtaUi pending_ota_ui_{};
  std::mutex mu_;
  EntityBindings ent_{};
  RelayLedBindings led_{};

  std::mutex state_mu_;
  std::string cached_state_json_;
  uint32_t last_state_hash_{0};
  uint32_t last_state_refresh_ms_{0};

  std::mutex cmd_mu_;
  std::condition_variable cmd_cv_;
  std::vector<PendingCmd> pending_cmds_;
  uint64_t next_cmd_seq_{0};
  uint64_t cmd_done_seq_{0};

  std::mutex sse_mu_;
  SseClient *sse_clients_[MAX_SSE_CLIENTS]{};
  uint64_t next_sse_conn_id_{0};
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
