#pragma once
// =====================================================================
// Ryvo mutually authenticated pairing, session & crypto core (ESP32)
// =====================================================================
// Enabled ONLY when RYVO_PAIRED_ONLY is defined (ryvo-room1-public.yaml).
// Zero hard-coded or shared secrets:
//   - NVS "RYID": unique random 128-bit board_id (non-secret identity)
//   - NVS "RYAP": unique random 16-char WPA2-PSK SoftAP password
//   - NVS "RYSC": unique random 20-char Crockford Base32 setup_code (100 bits)
//   - NVS "RYPR": up to 4 paired phone slots, each with its own 256-bit pair_key
//
// Protocol (ryvo-v1):
//   - Pairing: ephemeral P-256 ECDH + HKDF-SHA256 keyed by (ecdh || code)
//     with mutual HMAC confirmation. Never transmits pair_key in plaintext.
//   - Sessions: fresh board nonce + phone nonce -> HKDF s_key, mutual
//     board_proof verification, strictly increasing per-session replay
//     counter (in RAM -> zero NVS wear, reboot invalidates all sessions).
//   - Traffic: AES-256-GCM authenticated encryption bound to method, path,
//     session_id, direction ('C'/'R'/'E'), and seq.
//   - Reset: hold onboard BOOT button (GPIO0) for 10 s to reset pairing
//     & Wi-Fi (keeps board_id, setup_code & SoftAP password so card stays valid).
// =====================================================================

#if defined(USE_ESP32) && defined(RYVO_PAIRED_ONLY)

#include <cctype>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#include <aes/esp_aes_gcm.h>
#include <driver/gpio.h>
#include <esp_http_server.h>
#include <esp_netif.h>
#include <esp_random.h>
#include <esp_system.h>
#include <lwip/sockets.h>
#include <mdns.h>
#include <mbedtls/ecdh.h>
#include <mbedtls/ecp.h>
#include <mbedtls/gcm.h>
#include <mbedtls/md.h>
#include <mbedtls/platform_util.h>
#include <mbedtls/sha256.h>

#include "esphome/components/wifi/wifi_component.h"
#include "esphome/core/application.h"
#include "esphome/core/hal.h"
#include "esphome/core/log.h"
#include "esphome/core/preferences.h"

namespace ryvo_pairing {

static const char *const TAG = "ryvo_pairing";
static constexpr uint32_t ID_HASH = 0x52594944u;     // "RYID"
static constexpr uint32_t AP_HASH = 0x52594150u;     // "RYAP"
static constexpr uint32_t SC_HASH = 0x52595343u;     // "RYSC"
static constexpr uint32_t PR_HASH = 0x52595052u;     // "RYPR"
static constexpr uint16_t REC_VER = 1;
static constexpr size_t MAX_PHONE_SLOTS = 4;
static constexpr size_t MAX_SESSIONS = 6;
static constexpr size_t MAX_UNVERIFIED_SESSIONS = 2;
static constexpr uint32_t SESSION_TTL_MS = 15u * 60u * 1000u;
static constexpr uint32_t PAIR_WINDOW_MS = 120u * 1000u;
static constexpr uint32_t PAIR_HANDSHAKE_TTL_MS = 90u * 1000u;
static constexpr uint32_t MAX_PAIR_FAILS = 5;
static constexpr uint32_t RESET_HOLD_MS = 10u * 1000u;
static constexpr uint32_t RESET_BOOT_GUARD_MS = 3u * 1000u;

// ---------------------------------------------------------------------
// Low-level utility helpers
// ---------------------------------------------------------------------
inline void wipe(void *p, size_t n) {
  if (p != nullptr && n > 0) mbedtls_platform_zeroize(p, n);
}

inline bool ct_equal(const uint8_t *a, const uint8_t *b, size_t n) {
  uint8_t diff = 0;
  for (size_t i = 0; i < n; i++) diff |= static_cast<uint8_t>(a[i] ^ b[i]);
  return diff == 0;
}

inline uint32_t crc32_calc(const uint8_t *data, size_t len) {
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

inline int rng_cb(void *, unsigned char *out, size_t len) {
  if (len > 0) esp_fill_random(out, len);
  return 0;
}

inline std::string to_hex(const uint8_t *data, size_t len) {
  static const char kHex[] = "0123456789abcdef";
  std::string out;
  out.resize(len * 2);
  for (size_t i = 0; i < len; i++) {
    out[i * 2] = kHex[(data[i] >> 4) & 0x0F];
    out[i * 2 + 1] = kHex[data[i] & 0x0F];
  }
  return out;
}

inline bool from_hex(const std::string &hex, uint8_t *out, size_t expected_len) {
  if (hex.size() != expected_len * 2) return false;
  auto nib = [](char c) -> int {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
  };
  for (size_t i = 0; i < expected_len; i++) {
    const int hi = nib(hex[i * 2]);
    const int lo = nib(hex[i * 2 + 1]);
    if (hi < 0 || lo < 0) return false;
    out[i] = static_cast<uint8_t>((hi << 4) | lo);
  }
  return true;
}

inline std::string b64_encode(const uint8_t *data, size_t len) {
  static const char kTbl[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  std::string out;
  out.reserve(((len + 2) / 3) * 4);
  for (size_t i = 0; i < len; i += 3) {
    const uint32_t a = data[i];
    const uint32_t b = (i + 1 < len) ? data[i + 1] : 0;
    const uint32_t c = (i + 2 < len) ? data[i + 2] : 0;
    const uint32_t triple = (a << 16) | (b << 8) | c;
    out.push_back(kTbl[(triple >> 18) & 0x3F]);
    out.push_back(kTbl[(triple >> 12) & 0x3F]);
    out.push_back((i + 1 < len) ? kTbl[(triple >> 6) & 0x3F] : '=');
    out.push_back((i + 2 < len) ? kTbl[triple & 0x3F] : '=');
  }
  return out;
}

inline bool b64_decode(const std::string &in, std::vector<uint8_t> &out) {
  out.clear();
  if (in.empty()) return true;
  if (in.size() % 4 != 0) return false;
  auto val = [](unsigned char c) -> int {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1;
  };
  out.reserve((in.size() / 4) * 3);
  for (size_t i = 0; i < in.size(); i += 4) {
    const char c0 = in[i], c1 = in[i + 1], c2 = in[i + 2], c3 = in[i + 3];
    const int v0 = val(static_cast<unsigned char>(c0));
    const int v1 = val(static_cast<unsigned char>(c1));
    if (v0 < 0 || v1 < 0) return false;
    const bool p2 = (c2 == '=');
    const bool p3 = (c3 == '=');
    if (p2 && !p3) return false;
    if ((p2 || p3) && i + 4 != in.size()) return false;
    const int v2 = p2 ? 0 : val(static_cast<unsigned char>(c2));
    const int v3 = p3 ? 0 : val(static_cast<unsigned char>(c3));
    if (v2 < 0 || v3 < 0) return false;
    const uint32_t triple = (static_cast<uint32_t>(v0) << 18) | (static_cast<uint32_t>(v1) << 12) |
                            (static_cast<uint32_t>(v2) << 6) | static_cast<uint32_t>(v3);
    out.push_back(static_cast<uint8_t>((triple >> 16) & 0xFF));
    if (!p2) out.push_back(static_cast<uint8_t>((triple >> 8) & 0xFF));
    if (!p3) out.push_back(static_cast<uint8_t>(triple & 0xFF));
  }
  return true;
}

inline std::string random_alpha(size_t len, const char *alphabet, size_t alpha_len) {
  std::string out;
  out.resize(len);
  for (size_t i = 0; i < len; i++) {
    out[i] = alphabet[esp_random() % alpha_len];
  }
  return out;
}

inline std::string normalize_code(const std::string &raw) {
  std::string out;
  out.reserve(raw.size());
  for (unsigned char c : raw) {
    if (c == '-' || c == ' ' || c == '\t' || c == '\r' || c == '\n') continue;
    char u = static_cast<char>(toupper(c));
    if (u == 'O') u = '0';
    if (u == 'I' || u == 'L') u = '1';
    out.push_back(u);
  }
  return out;
}

inline std::string format_code_grouped(const std::string &code) {
  std::string out;
  for (size_t i = 0; i < code.size(); i++) {
    if (i > 0 && i % 4 == 0) out.push_back('-');
    out.push_back(code[i]);
  }
  return out;
}

inline std::string sanitize_label(const std::string &raw) {
  std::string out;
  for (unsigned char c : raw) {
    if (c >= 0x20 && c <= 0x7E && c != '"' && c != '\\') {
      out.push_back(static_cast<char>(c));
      if (out.size() >= 24) break;
    }
  }
  return out.empty() ? "Ryvo phone" : out;
}

inline void append_json_escaped(std::string &out, const std::string &s) {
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
          char b[8];
          snprintf(b, sizeof(b), "\\u%04x", c);
          out.append(b);
        } else {
          out.push_back(static_cast<char>(c));
        }
    }
  }
}

// Minimal strict JSON field extractors (avoids external ArduinoJson dependency).
inline bool json_skip_ws(const std::string &s, size_t &i) {
  while (i < s.size() && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n')) i++;
  return i < s.size();
}

inline bool json_find_value_pos(const std::string &json, const char *key, size_t &val_pos) {
  const std::string needle = std::string("\"") + key + "\"";
  size_t pos = 0;
  int depth = 0;
  bool in_str = false;
  while (pos < json.size()) {
    const char c = json[pos];
    if (in_str) {
      if (c == '\\') {
        pos += 2;
        continue;
      }
      if (c == '"') in_str = false;
      pos++;
      continue;
    }
    if (c == '{') {
      depth++;
      pos++;
      continue;
    }
    if (c == '}') {
      depth--;
      pos++;
      continue;
    }
    if (c == '"') {
      if (depth == 1 && json.compare(pos, needle.size(), needle) == 0) {
        size_t after = pos + needle.size();
        if (json_skip_ws(json, after) && json[after] == ':') {
          after++;
          if (json_skip_ws(json, after)) {
            val_pos = after;
            return true;
          }
        }
      }
      in_str = true;
      pos++;
      continue;
    }
    pos++;
  }
  return false;
}

inline bool json_get_string(const std::string &json, const char *key, std::string &out) {
  size_t i = 0;
  if (!json_find_value_pos(json, key, i) || json[i] != '"') return false;
  i++;
  out.clear();
  while (i < json.size()) {
    const char c = json[i++];
    if (c == '"') return true;
    if (c == '\\') {
      if (i >= json.size()) return false;
      const char e = json[i++];
      switch (e) {
        case '"': out.push_back('"'); break;
        case '\\': out.push_back('\\'); break;
        case '/': out.push_back('/'); break;
        case 'b': out.push_back('\b'); break;
        case 'f': out.push_back('\f'); break;
        case 'n': out.push_back('\n'); break;
        case 'r': out.push_back('\r'); break;
        case 't': out.push_back('\t'); break;
        case 'u': {
          if (i + 4 > json.size()) return false;
          unsigned int cp = 0;
          for (int d = 0; d < 4; d++) {
            const char hc = json[i + d];
            unsigned int nib = 0;
            if (hc >= '0' && hc <= '9') nib = static_cast<unsigned int>(hc - '0');
            else if (hc >= 'a' && hc <= 'f') nib = static_cast<unsigned int>(hc - 'a' + 10);
            else if (hc >= 'A' && hc <= 'F') nib = static_cast<unsigned int>(hc - 'A' + 10);
            else return false;
            cp = (cp << 4) | nib;
          }
          if (cp == 0) return false;
          i += 4;
          if (cp < 0x80) {
            out.push_back(static_cast<char>(cp));
          } else if (cp < 0x800) {
            out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
          } else {
            out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
          }
          break;
        }
        default: return false;
      }
    } else {
      out.push_back(c);
    }
  }
  return false;
}

inline bool json_get_int(const std::string &json, const char *key, int64_t &out) {
  size_t i = 0;
  if (!json_find_value_pos(json, key, i)) return false;
  char *endp = nullptr;
  const long long v = strtoll(json.c_str() + i, &endp, 10);
  if (endp == json.c_str() + i) return false;
  out = static_cast<int64_t>(v);
  return true;
}

inline bool json_get_double(const std::string &json, const char *key, double &out) {
  size_t i = 0;
  if (!json_find_value_pos(json, key, i)) return false;
  char *endp = nullptr;
  const double v = strtod(json.c_str() + i, &endp);
  if (endp == json.c_str() + i) return false;
  out = v;
  return true;
}

inline bool json_get_bool(const std::string &json, const char *key, bool &out) {
  size_t i = 0;
  if (!json_find_value_pos(json, key, i)) return false;
  if (json.compare(i, 4, "true") == 0) {
    out = true;
    return true;
  }
  if (json.compare(i, 5, "false") == 0) {
    out = false;
    return true;
  }
  return false;
}

// ---------------------------------------------------------------------
// Crypto primitives (mbedTLS 3.6)
// ---------------------------------------------------------------------
inline bool hmac_sha256(const uint8_t *key, size_t key_len, const uint8_t *msg, size_t msg_len, uint8_t out32[32]) {
  const mbedtls_md_info_t *info = mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
  if (info == nullptr) return false;
  return mbedtls_md_hmac(info, key, key_len, msg, msg_len, out32) == 0;
}

inline bool hkdf_sha256_32(const uint8_t *ikm, size_t ikm_len, const uint8_t *salt, size_t salt_len,
                           const uint8_t *info, size_t info_len, uint8_t out32[32]) {
  uint8_t zero_salt[32]{};
  if (salt == nullptr || salt_len == 0) {
    salt = zero_salt;
    salt_len = sizeof(zero_salt);
  }
  uint8_t prk[32]{};
  if (!hmac_sha256(salt, salt_len, ikm, ikm_len, prk)) return false;
  std::vector<uint8_t> t1_in(info_len + 1);
  if (info_len > 0) memcpy(t1_in.data(), info, info_len);
  t1_in[info_len] = 0x01;
  const bool ok = hmac_sha256(prk, 32, t1_in.data(), t1_in.size(), out32);
  wipe(prk, sizeof(prk));
  if (!t1_in.empty()) wipe(t1_in.data(), t1_in.size());
  return ok;
}

inline void build_nonce(uint8_t dir_byte, const uint8_t sid8[8], uint64_t seq, uint8_t out12[12]) {
  out12[0] = dir_byte;
  out12[1] = sid8[0];
  out12[2] = sid8[1];
  out12[3] = sid8[2];
  for (int i = 0; i < 8; i++) {
    out12[4 + i] = static_cast<uint8_t>((seq >> ((7 - i) * 8)) & 0xFF);
  }
}

inline bool aead_encrypt(const uint8_t key32[32], const uint8_t nonce12[12], const std::string &aad,
                         const uint8_t *pt, size_t pt_len, std::vector<uint8_t> &ct_and_tag) {
  esp_gcm_context gcm;
  esp_aes_gcm_init(&gcm);
  bool ok = esp_aes_gcm_setkey(&gcm, MBEDTLS_CIPHER_ID_AES, key32, 256) == 0;
  if (ok) {
    ct_and_tag.assign(pt_len + 16, 0);
    uint8_t tag[16]{};
    ok = esp_aes_gcm_crypt_and_tag(&gcm, MBEDTLS_GCM_ENCRYPT, pt_len, nonce12, 12,
                                   reinterpret_cast<const uint8_t *>(aad.data()), aad.size(),
                                   pt, pt_len > 0 ? ct_and_tag.data() : nullptr, 16, tag) == 0;
    if (ok) memcpy(ct_and_tag.data() + pt_len, tag, 16);
    wipe(tag, sizeof(tag));
  }
  esp_aes_gcm_free(&gcm);
  return ok;
}

inline bool aead_decrypt(const uint8_t key32[32], const uint8_t nonce12[12], const std::string &aad,
                         const uint8_t *ct_and_tag, size_t total_len, std::vector<uint8_t> &pt) {
  if (total_len < 16) return false;
  const size_t pt_len = total_len - 16;
  const uint8_t *tag = ct_and_tag + pt_len;
  esp_gcm_context gcm;
  esp_aes_gcm_init(&gcm);
  bool ok = esp_aes_gcm_setkey(&gcm, MBEDTLS_CIPHER_ID_AES, key32, 256) == 0;
  if (ok) {
    pt.assign(pt_len, 0);
    ok = esp_aes_gcm_auth_decrypt(&gcm, pt_len, nonce12, 12,
                                  reinterpret_cast<const uint8_t *>(aad.data()), aad.size(),
                                  tag, 16, ct_and_tag, pt_len > 0 ? pt.data() : nullptr) == 0;
    if (!ok && !pt.empty()) {
      wipe(pt.data(), pt.size());
      pt.clear();
    }
  }
  esp_aes_gcm_free(&gcm);
  return ok;
}

inline bool p256_ecdh_generate(const uint8_t peer_pub65[65], uint8_t our_pub65[65], uint8_t shared32[32]) {
  mbedtls_ecp_group grp;
  mbedtls_ecp_point peer_pt, our_pt;
  mbedtls_mpi d, z;
  mbedtls_ecp_group_init(&grp);
  mbedtls_ecp_point_init(&peer_pt);
  mbedtls_ecp_point_init(&our_pt);
  mbedtls_mpi_init(&d);
  mbedtls_mpi_init(&z);

  bool ok = false;
  size_t olen = 0;
  if (mbedtls_ecp_group_load(&grp, MBEDTLS_ECP_DP_SECP256R1) == 0 &&
      mbedtls_ecp_point_read_binary(&grp, &peer_pt, peer_pub65, 65) == 0 &&
      mbedtls_ecp_check_pubkey(&grp, &peer_pt) == 0 &&
      mbedtls_ecp_gen_keypair(&grp, &d, &our_pt, rng_cb, nullptr) == 0 &&
      mbedtls_ecp_point_write_binary(&grp, &our_pt, MBEDTLS_ECP_PF_UNCOMPRESSED, &olen, our_pub65, 65) == 0 &&
      olen == 65 &&
      mbedtls_ecdh_compute_shared(&grp, &z, &peer_pt, &d, rng_cb, nullptr) == 0 &&
      mbedtls_mpi_write_binary(&z, shared32, 32) == 0) {
    ok = true;
  }

  mbedtls_mpi_free(&z);
  mbedtls_mpi_free(&d);
  mbedtls_ecp_point_free(&our_pt);
  mbedtls_ecp_point_free(&peer_pt);
  mbedtls_ecp_group_free(&grp);
  return ok;
}

// ---------------------------------------------------------------------
// Persisted NVS records
// ---------------------------------------------------------------------
struct SavedIdRecord {
  uint32_t magic;
  uint16_t version;
  uint16_t reserved;
  uint8_t board_id[16];
  uint32_t crc32;
};

struct SavedApRecord {
  uint32_t magic;
  uint16_t version;
  uint16_t reserved;
  char password[17];
  uint8_t pad[3];
  uint32_t crc32;
};

struct SavedCodeRecord {
  uint32_t magic;
  uint16_t version;
  uint16_t reserved;
  char code[21];
  uint8_t pad[3];
  uint32_t crc32;
};

struct PhoneSlot {
  uint8_t active;
  uint8_t key_id;  // 1..4
  uint16_t reserved;
  uint32_t paired_at_s;
  char label[25];
  uint8_t pad[3];
  uint8_t pair_key[32];
};

struct SavedPhonesRecord {
  uint32_t magic;
  uint16_t version;
  uint16_t reserved;
  PhoneSlot slots[MAX_PHONE_SLOTS];
  uint32_t crc32;
};

struct SessionSnapshot {
  bool valid{false};
  uint8_t key_id{0};
  uint8_t sid8[8]{};
  uint8_t s_key[32]{};
};

// ---------------------------------------------------------------------
// Core pairing & session state manager
// ---------------------------------------------------------------------
class PairingManager {
 public:
  void set_reset_wipe_cb(void (*cb)()) { this->wipe_wifi_cb_ = cb; }
  void set_session_revoked_cb(void (*cb)(uint8_t key_id)) { this->revoked_cb_ = cb; }

  void apply_boot_security() {
    if (this->boot_applied_) return;
    this->boot_applied_ = true;

    this->id_pref_ = esphome::global_preferences->make_preference<SavedIdRecord>(ID_HASH, true);
    this->ap_pref_ = esphome::global_preferences->make_preference<SavedApRecord>(AP_HASH, true);
    this->sc_pref_ = esphome::global_preferences->make_preference<SavedCodeRecord>(SC_HASH, true);
    this->pr_pref_ = esphome::global_preferences->make_preference<SavedPhonesRecord>(PR_HASH, true);

    this->load_or_create_board_id_();
    std::string ap_pw = this->load_or_create_ap_pw_();
    std::string setup_code = this->load_or_create_setup_code_();
    this->load_phones_();

    // Unique per-board hostname (ryvo-<id6>) and SoftAP SSID (ryvo-<id6>-setup)
    // derived from NVS "RYID" so multiple boards never collide on a home LAN.
    static char s_hostname[32]{};
    static char s_friendly[64]{};
    this->hostname_ = "ryvo-" + to_hex(this->board_id_, 3);
    this->ap_ssid_ = this->hostname_ + "-setup";
    snprintf(s_hostname, sizeof(s_hostname), "%s", this->hostname_.c_str());
    const std::string cur_friendly = esphome::App.get_friendly_name();
    snprintf(s_friendly, sizeof(s_friendly), "%s", cur_friendly.c_str());
    esphome::App.pre_setup(s_hostname, strlen(s_hostname), s_friendly, strlen(s_friendly));

    if (esphome::wifi::global_wifi_component != nullptr && esphome::wifi::global_wifi_component->has_ap()) {
      auto ap = esphome::wifi::global_wifi_component->get_ap();
      ap.set_ssid(this->ap_ssid_);
      ap.set_password(ap_pw);
      esphome::wifi::global_wifi_component->set_ap(ap);
    }

    if (!this->has_any_phone()) {
      this->log_unclaimed_banner_(ap_pw, setup_code);
    } else {
      ESP_LOGI(TAG, "Paired mode active (%u paired phone(s), board_id=%s, host=%s.local)",
               static_cast<unsigned>(this->active_phone_count()), to_hex(this->board_id_, 16).c_str(),
               this->hostname_.c_str());
    }

    wipe(ap_pw.data(), ap_pw.size());
    wipe(setup_code.data(), setup_code.size());
  }

  void sync_hostname() {
    std::string host;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      host = this->hostname_;
    }
    if (host.empty()) return;
    mdns_hostname_set(host.c_str());
    mdns_instance_name_set(host.c_str());
    esp_netif_t *sta = esp_netif_get_handle_from_ifkey("WIFI_STA_DEF");
    if (sta != nullptr) {
      esp_netif_set_hostname(sta, host.c_str());
    }
  }

  std::string hostname() {
    std::lock_guard<std::mutex> lock(this->mu_);
    return this->hostname_;
  }

  std::string ap_ssid() {
    std::lock_guard<std::mutex> lock(this->mu_);
    return this->ap_ssid_;
  }

  void init_reset_button() {
    gpio_config_t cfg{};
    cfg.pin_bit_mask = (1ULL << GPIO_NUM_0);
    cfg.mode = GPIO_MODE_INPUT;
    cfg.pull_up_en = GPIO_PULLUP_ENABLE;
    cfg.pull_down_en = GPIO_PULLDOWN_DISABLE;
    cfg.intr_type = GPIO_INTR_DISABLE;
    gpio_config(&cfg);
    ESP_LOGI(TAG, "Physical reset button ready on GPIO0 (hold 10 s for full factory reset)");
  }

  void tick() {
    const uint32_t now = esphome::millis();

    // Expire LAN pairing window and stale handshakes.
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      if (this->lan_window_open_ && static_cast<int32_t>(now - this->lan_window_expires_ms_) >= 0) {
        this->close_lan_window_locked_();
        ESP_LOGI(TAG, "Second-phone LAN pairing window expired");
      }
      if (this->has_handshake_ && !this->handshake_waiting_wifi_ &&
          static_cast<int32_t>(now - this->handshake_expires_ms_) >= 0) {
        wipe(&this->hs_, sizeof(this->hs_));
        this->has_handshake_ = false;
      }
    }

    // Physical BOOT button (GPIO0) 10-second hold -> full factory reset.
    if (now < RESET_BOOT_GUARD_MS) return;
    const bool pressed = (gpio_get_level(GPIO_NUM_0) == 0);
    if (pressed) {
      if (!this->btn_down_) {
        this->btn_down_ = true;
        this->btn_down_ms_ = now;
        this->btn_warned_ = false;
      } else {
        const uint32_t held = now - this->btn_down_ms_;
        if (!this->btn_warned_ && held >= 3000u) {
          this->btn_warned_ = true;
          ESP_LOGW(TAG, "Reset button held 3 s; keep holding until 10 s for full factory reset");
        }
        if (held >= RESET_HOLD_MS && !this->reset_pending_) {
          this->reset_pending_ = true;
          this->factory_reset();
        }
      }
    } else {
      this->btn_down_ = false;
      this->btn_warned_ = false;
    }

    if (this->reboot_at_ms_ != 0 && static_cast<int32_t>(now - this->reboot_at_ms_) >= 0) {
      this->reboot_at_ms_ = 0;
      esp_restart();
    }
  }

  void factory_reset() {
    ESP_LOGW(TAG, "Reset triggered via GPIO0! Wiping pairings and Wi-Fi (preserving card code, AP password, room/LED settings).");
    std::string kept_ap;
    std::string kept_code;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      memset(this->phones_.slots, 0, sizeof(this->phones_.slots));
      this->save_phones_locked_();
      this->clear_all_sessions_locked_();
      this->close_lan_window_locked_();
      wipe(&this->hs_, sizeof(this->hs_));
      this->has_handshake_ = false;
      this->handshake_waiting_wifi_ = false;
      this->pair_wifi_last_seq_ = 0;
      this->fail_count_ = 0;
      this->lockout_until_ms_ = 0;

      // Preserve NVS "RYID", "RYAP", and "RYSC" so the printed customer card
      // stays valid after a 10-second reset.
      kept_ap = this->load_or_create_ap_pw_();
      kept_code = this->load_or_create_setup_code_();
    }
    if (this->revoked_cb_ != nullptr) this->revoked_cb_(0);
    if (this->wipe_wifi_cb_ != nullptr) this->wipe_wifi_cb_();
    this->log_unclaimed_banner_(kept_ap, kept_code);
    wipe(kept_ap.data(), kept_ap.size());
    wipe(kept_code.data(), kept_code.size());
    this->reboot_at_ms_ = esphome::millis() + 400u;
  }

  void schedule_reboot(uint32_t delay_ms) {
    this->reboot_at_ms_ = esphome::millis() + delay_ms;
  }

  std::string board_id_hex() {
    std::lock_guard<std::mutex> lock(this->mu_);
    return to_hex(this->board_id_, 16);
  }

  bool has_any_phone() {
    std::lock_guard<std::mutex> lock(this->mu_);
    return this->active_phone_count_locked_() > 0;
  }

  size_t active_phone_count() {
    std::lock_guard<std::mutex> lock(this->mu_);
    return this->active_phone_count_locked_();
  }

  static bool extract_ipv4_be_(const struct sockaddr_storage &addr, uint32_t &ip_be) {
    if (addr.ss_family == AF_INET) {
      ip_be = reinterpret_cast<const struct sockaddr_in *>(&addr)->sin_addr.s_addr;
      return true;
#if defined(LWIP_IPV6) && LWIP_IPV6
    } else if (addr.ss_family == AF_INET6) {
      const auto *bytes = reinterpret_cast<const struct sockaddr_in6 *>(&addr)->sin6_addr.s6_addr;
      const bool v4_mapped = bytes[0] == 0 && bytes[1] == 0 && bytes[2] == 0 && bytes[3] == 0 &&
                             bytes[4] == 0 && bytes[5] == 0 && bytes[6] == 0 && bytes[7] == 0 &&
                             bytes[8] == 0 && bytes[9] == 0 && bytes[10] == 0xFF && bytes[11] == 0xFF;
      if (!v4_mapped) return false;
      memcpy(&ip_be, bytes + 12, 4);
      return true;
#endif
    }
    return false;
  }

  static bool is_softap_client(httpd_req_t *req) {
    if (req == nullptr) return false;
    const int fd = httpd_req_to_sockfd(req);
    if (fd < 0) return false;
    struct sockaddr_storage addr{};
    socklen_t len = sizeof(addr);
    if (getpeername(fd, reinterpret_cast<struct sockaddr *>(&addr), &len) != 0) return false;
    uint32_t ip_be = 0;
    if (!extract_ipv4_be_(addr, ip_be)) return false;
    const uint8_t *oct = reinterpret_cast<const uint8_t *>(&ip_be);
    if (!(oct[0] == 192 && oct[1] == 168 && oct[2] == 4)) return false;

    struct sockaddr_storage local{};
    socklen_t local_len = sizeof(local);
    if (getsockname(fd, reinterpret_cast<struct sockaddr *>(&local), &local_len) != 0) return false;
    uint32_t local_ip_be = 0;
    if (!extract_ipv4_be_(local, local_ip_be)) return false;
    esp_netif_t *ap_netif = esp_netif_get_handle_from_ifkey("WIFI_AP_DEF");
    if (ap_netif != nullptr) {
      esp_netif_ip_info_t ip_info{};
      if (esp_netif_get_ip_info(ap_netif, &ip_info) != ESP_OK || ip_info.ip.addr == 0) {
        return false;
      }
      if (local_ip_be != ip_info.ip.addr) return false;
    }
    return true;
  }

  // Open a one-time 120 s LAN pairing window for a second phone.
  bool open_lan_window(std::string &token_out, uint32_t &expires_in_s, std::string &err_out) {
    static const char kCrock[] = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    std::lock_guard<std::mutex> lock(this->mu_);
    if (this->find_free_slot_locked_() < 0) {
      err_out = "slots_full";
      return false;
    }
    this->lan_token_ = random_alpha(20, kCrock, sizeof(kCrock) - 1);
    this->lan_window_open_ = true;
    this->lan_window_expires_ms_ = esphome::millis() + PAIR_WINDOW_MS;
    this->lan_window_fails_ = 0;
    token_out = this->lan_token_;
    expires_in_s = PAIR_WINDOW_MS / 1000u;
    ESP_LOGI(TAG, "Opened 120 s second-phone pairing window");
    return true;
  }

  bool list_phones_json(std::string &out) {
    std::lock_guard<std::mutex> lock(this->mu_);
    out = "{\"ok\":true,\"max_slots\":4,\"devices\":[";
    bool first = true;
    for (size_t i = 0; i < MAX_PHONE_SLOTS; i++) {
      const auto &s = this->phones_.slots[i];
      if (!s.active) continue;
      if (!first) out.push_back(',');
      first = false;
      char hdr[64];
      snprintf(hdr, sizeof(hdr), "{\"key_id\":%u,\"paired_at_s\":%u,\"label\":\"",
               static_cast<unsigned>(s.key_id), static_cast<unsigned>(s.paired_at_s));
      out.append(hdr);
      append_json_escaped(out, std::string(s.label));
      out.append("\"}");
    }
    out.append("]}");
    return true;
  }

  bool revoke_phone(uint8_t key_id, uint8_t caller_key_id, std::string &err_out) {
    void (*revoked_cb)(uint8_t) = nullptr;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      if (key_id < 1 || key_id > MAX_PHONE_SLOTS) {
        err_out = "invalid_key_id";
        return false;
      }
      auto &slot = this->phones_.slots[key_id - 1];
      if (!slot.active) {
        err_out = "not_found";
        return false;
      }
      if (this->active_phone_count_locked_() <= 1 && key_id == caller_key_id) {
        err_out = "last_phone";
        return false;
      }
      PhoneSlot backup = slot;
      wipe(&slot, sizeof(slot));
      if (!this->save_phones_locked_()) {
        slot = backup;
        wipe(&backup, sizeof(backup));
        err_out = "storage_error";
        return false;
      }
      wipe(&backup, sizeof(backup));
      for (auto &sess : this->sessions_) {
        if (sess.used && sess.key_id == key_id) {
          wipe(&sess, sizeof(sess));
        }
      }
      revoked_cb = this->revoked_cb_;
    }
    if (revoked_cb != nullptr) revoked_cb(key_id);
    ESP_LOGI(TAG, "Revoked paired phone slot %u", static_cast<unsigned>(key_id));
    return true;
  }

  // Pairing step 1: P-256 ECDH + HKDF with per-board setup_code (ap) or lan_token (lan).
  bool pair_start(const std::string &mode, const std::string &q_c_hex, const std::string &c_nonce_hex,
                  const std::string &label_raw, bool is_ap_peer, int &http_code, std::string &resp_json) {
    const uint32_t now = esphome::millis();
    uint8_t q_c[65]{};
    uint8_t c_nonce[16]{};
    if (!from_hex(q_c_hex, q_c, 65) || q_c[0] != 0x04 || !from_hex(c_nonce_hex, c_nonce, 16)) {
      http_code = 400;
      resp_json = "{\"ok\":false,\"error\":\"invalid_params\"}";
      return false;
    }

    std::lock_guard<std::mutex> lock(this->mu_);
    if (this->lockout_until_ms_ != 0 && static_cast<int32_t>(now - this->lockout_until_ms_) < 0) {
      http_code = 429;
      resp_json = "{\"ok\":false,\"error\":\"rate_limited\"}";
      return false;
    }

    std::string active_code;
    bool is_ap_mode = (mode == "ap");
    if (is_ap_mode) {
      if (this->active_phone_count_locked_() > 0) {
        http_code = 403;
        resp_json = "{\"ok\":false,\"error\":\"already_paired\"}";
        return false;
      }
      if (!is_ap_peer) {
        http_code = 403;
        resp_json = "{\"ok\":false,\"error\":\"hotspot_only\"}";
        return false;
      }
      active_code = this->setup_code_;
    } else if (mode == "lan") {
      if (!this->lan_window_open_ || static_cast<int32_t>(now - this->lan_window_expires_ms_) >= 0) {
        this->close_lan_window_locked_();
        http_code = 403;
        resp_json = "{\"ok\":false,\"error\":\"pairing_closed\"}";
        return false;
      }
      active_code = this->lan_token_;
    } else {
      http_code = 400;
      resp_json = "{\"ok\":false,\"error\":\"invalid_mode\"}";
      return false;
    }

    const int free_idx = this->find_free_slot_locked_();
    if (free_idx < 0) {
      http_code = 409;
      resp_json = "{\"ok\":false,\"error\":\"slots_full\"}";
      return false;
    }

    if (this->has_handshake_ &&
        (this->handshake_waiting_wifi_ || static_cast<int32_t>(now - this->handshake_expires_ms_) < 0)) {
      http_code = 409;
      resp_json = "{\"ok\":false,\"error\":\"busy\"}";
      wipe(active_code.data(), active_code.size());
      return false;
    }

    uint8_t q_b[65]{};
    uint8_t shared[32]{};
    if (!p256_ecdh_generate(q_c, q_b, shared)) {
      wipe(active_code.data(), active_code.size());
      http_code = 400;
      resp_json = "{\"ok\":false,\"error\":\"invalid_pubkey\"}";
      return false;
    }

    uint8_t pair_id[8]{};
    uint8_t b_nonce[16]{};
    esp_fill_random(pair_id, sizeof(pair_id));
    esp_fill_random(b_nonce, sizeof(b_nonce));
    const uint8_t key_id = static_cast<uint8_t>(free_idx + 1);
    const std::string bid_hex = to_hex(this->board_id_, 16);
    const std::string pid_hex = to_hex(pair_id, 8);
    const std::string b_nonce_hex = to_hex(b_nonce, 16);

    // Derive pair_key = HKDF-SHA256(shared || code, c_nonce || b_nonce, "ryvo-pair-v1|" + board_id + "|" + key_id)
    std::vector<uint8_t> ikm(32 + active_code.size());
    memcpy(ikm.data(), shared, 32);
    memcpy(ikm.data() + 32, active_code.data(), active_code.size());
    wipe(shared, sizeof(shared));
    wipe(active_code.data(), active_code.size());

    uint8_t salt[32]{};
    memcpy(salt, c_nonce, 16);
    memcpy(salt + 16, b_nonce, 16);
    const std::string info = "ryvo-pair-v1|" + bid_hex + "|" + std::to_string(key_id);
    uint8_t pair_key[32]{};
    const bool ok1 = hkdf_sha256_32(ikm.data(), ikm.size(), salt, 32,
                                    reinterpret_cast<const uint8_t *>(info.data()), info.size(), pair_key);
    wipe(ikm.data(), ikm.size());

    // Derive confirm_key = HKDF-SHA256(pair_key, "confirm", Q_c || Q_b)
    uint8_t pubs[130]{};
    memcpy(pubs, q_c, 65);
    memcpy(pubs + 65, q_b, 65);
    static const uint8_t kConfirmSalt[] = "confirm";
    uint8_t confirm_key[32]{};
    const bool ok2 = ok1 && hkdf_sha256_32(pair_key, 32, kConfirmSalt, 7, pubs, sizeof(pubs), confirm_key);
    if (!ok2) {
      wipe(pair_key, sizeof(pair_key));
      wipe(confirm_key, sizeof(confirm_key));
      http_code = 500;
      resp_json = "{\"ok\":false,\"error\":\"crypto_error\"}";
      return false;
    }

    const std::string b_msg = "b|" + pid_hex + "|" + std::to_string(key_id) + "|" + c_nonce_hex + "|" + b_nonce_hex;
    uint8_t b_mac[32]{};
    hmac_sha256(confirm_key, 32, reinterpret_cast<const uint8_t *>(b_msg.data()), b_msg.size(), b_mac);

    wipe(&this->hs_, sizeof(this->hs_));
    memcpy(this->hs_.pair_id, pair_id, 8);
    memcpy(this->hs_.c_nonce, c_nonce, 16);
    memcpy(this->hs_.b_nonce, b_nonce, 16);
    memcpy(this->hs_.pair_key, pair_key, 32);
    memcpy(this->hs_.confirm_key, confirm_key, 32);
    this->hs_.key_id = key_id;
    this->hs_.is_ap_mode = is_ap_mode;
    const std::string clean_label = sanitize_label(label_raw);
    strncpy(this->hs_.label, clean_label.c_str(), sizeof(this->hs_.label) - 1);
    this->has_handshake_ = true;
    this->handshake_waiting_wifi_ = false;
    this->pair_wifi_last_seq_ = 0;
    this->handshake_expires_ms_ = now + PAIR_HANDSHAKE_TTL_MS;

    wipe(pair_key, sizeof(pair_key));
    wipe(confirm_key, sizeof(confirm_key));

    resp_json = "{\"ok\":true,\"pair_id\":\"";
    resp_json.append(pid_hex);
    resp_json.append("\",\"key_id\":");
    resp_json.append(std::to_string(key_id));
    resp_json.append(",\"board_id\":\"");
    resp_json.append(bid_hex);
    resp_json.append("\",\"hostname\":\"");
    append_json_escaped(resp_json, this->hostname_ + ".local");
    resp_json.append("\",\"ap_ssid\":\"");
    append_json_escaped(resp_json, this->ap_ssid_);
    resp_json.append("\",\"proto_ver\":1,\"min_app_ver\":\"1.1.0\",\"friendly_name\":\"");
    append_json_escaped(resp_json, esphome::App.get_friendly_name());
    resp_json.append("\",\"fw_version\":\"");
#ifdef ESPHOME_PROJECT_VERSION
    append_json_escaped(resp_json, std::string(ESPHOME_PROJECT_VERSION));
#endif
    resp_json.append("\",\"q_b\":\"");
    resp_json.append(to_hex(q_b, 65));
    resp_json.append("\",\"b_nonce\":\"");
    resp_json.append(b_nonce_hex);
    resp_json.append("\",\"board_confirm\":\"");
    resp_json.append(to_hex(b_mac, 32));
    resp_json.append("\"}");
    http_code = 200;
    return true;
  }

  // Encrypted SoftAP-only 2.4 GHz Wi-Fi scan during unclaimed onboarding.
  bool decrypt_pair_wifi(const std::string &pair_id_hex, uint64_t seq, const std::string &ct_b64,
                         std::string &pt_out, uint8_t confirm_key_out[32], int &http_code, std::string &err_out) {
    uint8_t pid[8]{};
    if (!from_hex(pair_id_hex, pid, 8) || seq == 0) {
      http_code = 400;
      err_out = "invalid_params";
      return false;
    }
    const uint32_t now = esphome::millis();
    std::lock_guard<std::mutex> lock(this->mu_);
    if (this->active_phone_count_locked_() > 0) {
      http_code = 403;
      err_out = "already_paired";
      return false;
    }
    if (!this->has_handshake_ || !this->hs_.is_ap_mode || this->handshake_waiting_wifi_ ||
        !ct_equal(this->hs_.pair_id, pid, 8) ||
        static_cast<int32_t>(now - this->handshake_expires_ms_) >= 0) {
      http_code = 401;
      err_out = "no_handshake";
      return false;
    }
    if (seq <= this->pair_wifi_last_seq_) {
      http_code = 401;
      err_out = "replay";
      return false;
    }
    std::vector<uint8_t> ct;
    if (!b64_decode(ct_b64, ct) || ct.size() < 16) {
      http_code = 400;
      err_out = "bad_ct";
      return false;
    }
    uint8_t nonce[12]{};
    build_nonce('Q', pid, seq, nonce);
    const std::string aad = "Q\n" + pair_id_hex + "\n" + std::to_string(seq);
    std::vector<uint8_t> pt;
    if (!aead_decrypt(this->hs_.confirm_key, nonce, aad, ct.data(), ct.size(), pt)) {
      http_code = 401;
      err_out = "bad_mac";
      return false;
    }
    this->pair_wifi_last_seq_ = seq;
    this->handshake_expires_ms_ = now + PAIR_HANDSHAKE_TTL_MS;
    memcpy(confirm_key_out, this->hs_.confirm_key, 32);
    pt_out.assign(reinterpret_cast<const char *>(pt.data()), pt.size());
    if (!pt.empty()) wipe(pt.data(), pt.size());
    return true;
  }

  static bool encrypt_pair_wifi_reply(const uint8_t confirm_key[32], const std::string &pair_id_hex,
                                      uint64_t seq, int status_code, const std::string &plain_json,
                                      std::string &envelope_out) {
    uint8_t pid[8]{};
    if (!from_hex(pair_id_hex, pid, 8)) return false;
    uint8_t nonce[12]{};
    build_nonce('A', pid, seq, nonce);
    const std::string aad = "A\n" + pair_id_hex + "\n" + std::to_string(seq) + "\n" + std::to_string(status_code);
    std::vector<uint8_t> ct;
    if (!aead_encrypt(confirm_key, nonce, aad,
                      reinterpret_cast<const uint8_t *>(plain_json.data()), plain_json.size(), ct)) {
      return false;
    }
    envelope_out = "{\"ct\":\"";
    envelope_out.append(b64_encode(ct.data(), ct.size()));
    envelope_out.append("\"}");
    return true;
  }

  // Pairing step 2: verify phone_confirm, optionally decrypt enc_wifi, commit or stage.
  bool pair_finish(const std::string &pair_id_hex, const std::string &phone_confirm_hex,
                   const std::string &enc_wifi_b64, bool is_ap_peer,
                   bool &want_wifi, std::string &wifi_ssid, std::string &wifi_pass, bool &wifi_hidden,
                   std::string &fin_mac_hex, uint8_t &out_key_id, std::string &out_board_id,
                   uint8_t out_confirm_key[32], bool &out_is_ap_mode,
                   int &http_code, std::string &err_out) {
    want_wifi = false;
    uint8_t pid[8]{};
    uint8_t phone_mac[32]{};
    if (!from_hex(pair_id_hex, pid, 8) || !from_hex(phone_confirm_hex, phone_mac, 32)) {
      http_code = 400;
      err_out = "invalid_params";
      return false;
    }

    const uint32_t now = esphome::millis();
    std::lock_guard<std::mutex> lock(this->mu_);
    if (!this->has_handshake_ || this->handshake_waiting_wifi_ ||
        !ct_equal(this->hs_.pair_id, pid, 8) ||
        static_cast<int32_t>(now - this->handshake_expires_ms_) >= 0) {
      http_code = 401;
      err_out = "no_handshake";
      return false;
    }
    if (this->hs_.is_ap_mode && !is_ap_peer) {
      http_code = 403;
      err_out = "hotspot_only";
      return false;
    }

    const std::string c_msg = "c|" + pair_id_hex + "|" + std::to_string(this->hs_.key_id) + "|" +
                              to_hex(this->hs_.c_nonce, 16) + "|" + to_hex(this->hs_.b_nonce, 16);
    uint8_t expect_mac[32]{};
    hmac_sha256(this->hs_.confirm_key, 32, reinterpret_cast<const uint8_t *>(c_msg.data()), c_msg.size(), expect_mac);
    if (!ct_equal(phone_mac, expect_mac, 32)) {
      this->record_pair_failure_locked_(this->hs_.is_ap_mode, now);
      wipe(&this->hs_, sizeof(this->hs_));
      this->has_handshake_ = false;
      http_code = 401;
      err_out = "invalid_code";
      return false;
    }

    this->fail_count_ = 0;
    this->lockout_until_ms_ = 0;
    memcpy(out_confirm_key, this->hs_.confirm_key, 32);
    out_key_id = this->hs_.key_id;
    out_board_id = to_hex(this->board_id_, 16);
    out_is_ap_mode = this->hs_.is_ap_mode;

    if (!enc_wifi_b64.empty()) {
      std::vector<uint8_t> raw_ct;
      if (!b64_decode(enc_wifi_b64, raw_ct) || raw_ct.size() < 16) {
        http_code = 400;
        err_out = "invalid_wifi_payload";
        return false;
      }
      uint8_t nonce[12]{};
      nonce[0] = 'W';
      memcpy(nonce + 1, pid, 8);
      nonce[9] = 0;
      nonce[10] = 0;
      nonce[11] = 1;
      const std::string aad = "pair-wifi|" + pair_id_hex;
      std::vector<uint8_t> pt;
      const bool dec_ok = aead_decrypt(this->hs_.confirm_key, nonce, aad, raw_ct.data(), raw_ct.size(), pt);
      if (!dec_ok) {
        http_code = 401;
        err_out = "bad_wifi_mac";
        return false;
      }
      std::string wifi_json(reinterpret_cast<const char *>(pt.data()), pt.size());
      wipe(pt.data(), pt.size());
      wifi_hidden = false;
      const bool ok_s = json_get_string(wifi_json, "ssid", wifi_ssid);
      json_get_string(wifi_json, "password", wifi_pass);
      json_get_bool(wifi_json, "hidden", wifi_hidden);
      wipe(wifi_json.data(), wifi_json.size());
      if (!ok_s || wifi_ssid.empty() || wifi_ssid.size() > 32) {
        wipe(wifi_pass.data(), wifi_pass.size());
        http_code = 400;
        err_out = "invalid_ssid";
        return false;
      }
      want_wifi = true;
      this->handshake_waiting_wifi_ = true;
      const std::string f_msg = "f|" + pair_id_hex + "|0";
      uint8_t f_mac[32]{};
      hmac_sha256(this->hs_.confirm_key, 32, reinterpret_cast<const uint8_t *>(f_msg.data()), f_msg.size(), f_mac);
      fin_mac_hex = to_hex(f_mac, 32);
      return true;
    }

    // No Wi-Fi change needed (LAN second-phone pairing or already connected): commit now!
    if (!this->commit_handshake_locked_()) {
      http_code = 500;
      err_out = "storage_error";
      return false;
    }
    const std::string f_msg = "f|" + pair_id_hex + "|1";
    uint8_t f_mac[32]{};
    hmac_sha256(out_confirm_key, 32, reinterpret_cast<const uint8_t *>(f_msg.data()), f_msg.size(), f_mac);
    fin_mac_hex = to_hex(f_mac, 32);
    return true;
  }

  void commit_pending_pair() {
    std::lock_guard<std::mutex> lock(this->mu_);
    if (!this->has_handshake_ || !this->handshake_waiting_wifi_) return;
    if (this->commit_handshake_locked_()) {
      ESP_LOGI(TAG, "First-time paired phone committed to NVS after Wi-Fi verified");
    }
  }

  void clear_pending_pair() {
    std::lock_guard<std::mutex> lock(this->mu_);
    if (!this->has_handshake_ || !this->handshake_waiting_wifi_) return;
    wipe(&this->hs_, sizeof(this->hs_));
    this->has_handshake_ = false;
    this->handshake_waiting_wifi_ = false;
    ESP_LOGW(TAG, "Staged pairing cleared after Wi-Fi failure; hotspot ready to retry");
  }

  // Mutual session setup: POST /ryvo/v1/auth/hello
  bool auth_hello(uint8_t key_id, const std::string &c_nonce_hex, int &http_code, std::string &resp_json) {
    uint8_t c_nonce[16]{};
    if (key_id < 1 || key_id > MAX_PHONE_SLOTS || !from_hex(c_nonce_hex, c_nonce, 16)) {
      http_code = 400;
      resp_json = "{\"ok\":false,\"error\":\"invalid_params\"}";
      return false;
    }

    const uint32_t now = esphome::millis();
    std::lock_guard<std::mutex> lock(this->mu_);
    const auto &slot = this->phones_.slots[key_id - 1];
    if (!slot.active) {
      http_code = 401;
      resp_json = "{\"ok\":false,\"error\":\"unknown_key\"}";
      return false;
    }

    // Cap unverified sessions so unauthenticated auth/hello floods never evict verified sessions.
    int free_idx = -1;
    size_t unverified_count = 0;
    int oldest_unver_idx = -1;
    uint32_t oldest_unver_touch = 0;
    for (size_t i = 0; i < MAX_SESSIONS; i++) {
      auto &cand = this->sessions_[i];
      if (!cand.used) {
        if (free_idx < 0) free_idx = static_cast<int>(i);
        continue;
      }
      if (static_cast<int32_t>(now - cand.expires_ms) >= 0) {
        wipe(&cand, sizeof(cand));
        if (free_idx < 0) free_idx = static_cast<int>(i);
        continue;
      }
      if (!cand.verified) {
        unverified_count++;
        if (oldest_unver_idx < 0 || static_cast<int32_t>(cand.last_touch_ms - oldest_unver_touch) < 0) {
          oldest_unver_touch = cand.last_touch_ms;
          oldest_unver_idx = static_cast<int>(i);
        }
      }
    }
    int idx = -1;
    if (unverified_count >= MAX_UNVERIFIED_SESSIONS && oldest_unver_idx >= 0) {
      idx = oldest_unver_idx;
    } else if (free_idx >= 0) {
      idx = free_idx;
    } else if (oldest_unver_idx >= 0) {
      idx = oldest_unver_idx;
    } else {
      http_code = 503;
      resp_json = "{\"ok\":false,\"error\":\"sessions_full\"}";
      return false;
    }

    uint8_t sid8[8]{};
    uint8_t b_nonce[16]{};
    esp_fill_random(sid8, 8);
    esp_fill_random(b_nonce, 16);
    const std::string sid_hex = to_hex(sid8, 8);
    const std::string bid_hex = to_hex(this->board_id_, 16);
    const std::string b_nonce_hex = to_hex(b_nonce, 16);

    uint8_t salt[32]{};
    memcpy(salt, c_nonce, 16);
    memcpy(salt + 16, b_nonce, 16);
    const std::string info = "ryvo-sess-v1|" + bid_hex + "|" + std::to_string(key_id) + "|" + sid_hex;
    uint8_t s_key[32]{};
    if (!hkdf_sha256_32(slot.pair_key, 32, salt, 32,
                        reinterpret_cast<const uint8_t *>(info.data()), info.size(), s_key)) {
      http_code = 500;
      resp_json = "{\"ok\":false,\"error\":\"crypto_error\"}";
      return false;
    }

    const std::string proof_msg = "board|" + sid_hex + "|" + c_nonce_hex + "|" + b_nonce_hex;
    uint8_t board_proof[32]{};
    hmac_sha256(s_key, 32, reinterpret_cast<const uint8_t *>(proof_msg.data()), proof_msg.size(), board_proof);

    auto &s = this->sessions_[idx];
    wipe(&s, sizeof(s));
    s.used = true;
    s.key_id = key_id;
    memcpy(s.sid8, sid8, 8);
    memcpy(s.s_key, s_key, 32);
    s.last_seq = 0;
    s.last_touch_ms = now;
    s.expires_ms = now + SESSION_TTL_MS;
    wipe(s_key, sizeof(s_key));

    resp_json = "{\"ok\":true,\"session_id\":\"";
    resp_json.append(sid_hex);
    resp_json.append("\",\"b_nonce\":\"");
    resp_json.append(b_nonce_hex);
    resp_json.append("\",\"board_id\":\"");
    resp_json.append(bid_hex);
    resp_json.append("\",\"hostname\":\"");
    append_json_escaped(resp_json, this->hostname_ + ".local");
    resp_json.append("\",\"ap_ssid\":\"");
    append_json_escaped(resp_json, this->ap_ssid_);
    resp_json.append("\",\"proto_ver\":1,\"min_app_ver\":\"1.1.0\",\"friendly_name\":\"");
    append_json_escaped(resp_json, esphome::App.get_friendly_name());
    resp_json.append("\",\"fw_version\":\"");
#ifdef ESPHOME_PROJECT_VERSION
    append_json_escaped(resp_json, std::string(ESPHOME_PROJECT_VERSION));
#endif
    resp_json.append("\",\"fw_ver\":\"");
#ifdef ESPHOME_PROJECT_VERSION
    append_json_escaped(resp_json, std::string(ESPHOME_PROJECT_VERSION));
#endif
    resp_json.append("\",\"expires_in_s\":");
    resp_json.append(std::to_string(SESSION_TTL_MS / 1000u));
    resp_json.append(",\"board_proof\":\"");
    resp_json.append(to_hex(board_proof, 32));
    resp_json.append("\"}");
    http_code = 200;
    return true;
  }

  // Verify GET or streaming HMAC header AND atomically advance replay counter ONLY on valid MAC.
  bool verify_hmac_request(const std::string &sid_hex, uint64_t seq, const std::string &sig_hex,
                           const std::string &signed_msg, SessionSnapshot &snap_out) {
    uint8_t sid8[8]{};
    uint8_t sig[32]{};
    if (!from_hex(sid_hex, sid8, 8) || !from_hex(sig_hex, sig, 32) || seq == 0) return false;

    const uint32_t now = esphome::millis();
    std::lock_guard<std::mutex> lock(this->mu_);
    Session *s = this->find_session_locked_(sid8, now);
    if (s == nullptr || seq <= s->last_seq) return false;

    uint8_t expect[32]{};
    hmac_sha256(s->s_key, 32, reinterpret_cast<const uint8_t *>(signed_msg.data()), signed_msg.size(), expect);
    if (!ct_equal(sig, expect, 32)) return false;

    s->last_seq = seq;
    s->verified = true;
    s->last_touch_ms = now;
    snap_out.valid = true;
    snap_out.key_id = s->key_id;
    memcpy(snap_out.sid8, s->sid8, 8);
    memcpy(snap_out.s_key, s->s_key, 32);
    return true;
  }

  // Decrypt & verify an AES-256-GCM POST request body AND advance replay counter ONLY on valid tag.
  bool decrypt_post_request(const std::string &sid_hex, uint64_t seq, const std::string &path,
                            const std::string &ct_b64, std::string &pt_out, SessionSnapshot &snap_out) {
    uint8_t sid8[8]{};
    if (!from_hex(sid_hex, sid8, 8) || seq == 0) return false;
    std::vector<uint8_t> ct;
    if (!b64_decode(ct_b64, ct) || ct.size() < 16) return false;

    const uint32_t now = esphome::millis();
    std::lock_guard<std::mutex> lock(this->mu_);
    Session *s = this->find_session_locked_(sid8, now);
    if (s == nullptr || seq <= s->last_seq) return false;

    uint8_t nonce[12]{};
    build_nonce('C', sid8, seq, nonce);
    const std::string aad = "C\nPOST\n" + path + "\n" + sid_hex + "\n" + std::to_string(seq);
    std::vector<uint8_t> pt;
    if (!aead_decrypt(s->s_key, nonce, aad, ct.data(), ct.size(), pt)) return false;

    s->last_seq = seq;
    s->verified = true;
    s->last_touch_ms = now;
    pt_out.assign(reinterpret_cast<const char *>(pt.data()), pt.size());
    if (!pt.empty()) wipe(pt.data(), pt.size());
    snap_out.valid = true;
    snap_out.key_id = s->key_id;
    memcpy(snap_out.sid8, s->sid8, 8);
    memcpy(snap_out.s_key, s->s_key, 32);
    return true;
  }

  bool is_session_alive(const uint8_t sid8[8], uint8_t key_id) {
    const uint32_t now = esphome::millis();
    std::lock_guard<std::mutex> lock(this->mu_);
    Session *s = this->find_session_locked_(sid8, now);
    return s != nullptr && s->key_id == key_id;
  }

  bool alloc_sse_seq(const uint8_t sid8[8], uint8_t key_id, uint64_t &seq_out) {
    const uint32_t now = esphome::millis();
    std::lock_guard<std::mutex> lock(this->mu_);
    Session *s = this->find_session_locked_(sid8, now);
    if (s == nullptr || s->key_id != key_id || s->next_sse_seq == UINT64_MAX) return false;
    seq_out = ++s->next_sse_seq;
    return true;
  }

  static bool encrypt_response(const SessionSnapshot &snap, const std::string &path, uint64_t seq, int status_code,
                               const std::string &plain_json, std::string &envelope_out) {
    uint8_t nonce[12]{};
    build_nonce('R', snap.sid8, seq, nonce);
    const std::string sid_hex = to_hex(snap.sid8, 8);
    const std::string aad = "R\n" + path + "\n" + sid_hex + "\n" + std::to_string(seq) + "\n" + std::to_string(status_code);
    std::vector<uint8_t> ct;
    if (!aead_encrypt(snap.s_key, nonce, aad,
                      reinterpret_cast<const uint8_t *>(plain_json.data()), plain_json.size(), ct)) {
      return false;
    }
    envelope_out = "{\"ct\":\"";
    envelope_out.append(b64_encode(ct.data(), ct.size()));
    envelope_out.append("\"}");
    return true;
  }

  static bool encrypt_sse_event(const SessionSnapshot &snap, uint64_t sse_seq, const std::string &plain_json,
                                std::string &event_frame_out) {
    uint8_t nonce[12]{};
    build_nonce('E', snap.sid8, sse_seq, nonce);
    const std::string sid_hex = to_hex(snap.sid8, 8);
    const std::string aad = "E\n" + sid_hex + "\n" + std::to_string(sse_seq);
    std::vector<uint8_t> ct;
    if (!aead_encrypt(snap.s_key, nonce, aad,
                      reinterpret_cast<const uint8_t *>(plain_json.data()), plain_json.size(), ct)) {
      return false;
    }
    event_frame_out = "event: state\ndata: {\"n\":";
    event_frame_out.append(std::to_string(sse_seq));
    event_frame_out.append(",\"ct\":\"");
    event_frame_out.append(b64_encode(ct.data(), ct.size()));
    event_frame_out.append("\"}\n\n");
    return true;
  }

 private:
  struct HandshakeState {
    uint8_t pair_id[8]{};
    uint8_t c_nonce[16]{};
    uint8_t b_nonce[16]{};
    uint8_t pair_key[32]{};
    uint8_t confirm_key[32]{};
    uint8_t key_id{0};
    bool is_ap_mode{false};
    char label[25]{};
  };

  struct Session {
    bool used{false};
    bool verified{false};
    uint8_t key_id{0};
    uint8_t sid8[8]{};
    uint8_t s_key[32]{};
    uint64_t last_seq{0};
    uint64_t next_sse_seq{0};
    uint32_t last_touch_ms{0};
    uint32_t expires_ms{0};
  };

  void load_or_create_board_id_() {
    SavedIdRecord rec{};
    if (this->id_pref_.load(&rec) && rec.magic == ID_HASH && rec.version == REC_VER &&
        rec.crc32 == crc32_calc(reinterpret_cast<const uint8_t *>(&rec), offsetof(SavedIdRecord, crc32))) {
      memcpy(this->board_id_, rec.board_id, 16);
      return;
    }
    esp_fill_random(this->board_id_, 16);
    rec.magic = ID_HASH;
    rec.version = REC_VER;
    rec.reserved = 0;
    memcpy(rec.board_id, this->board_id_, 16);
    rec.crc32 = crc32_calc(reinterpret_cast<const uint8_t *>(&rec), offsetof(SavedIdRecord, crc32));
    this->id_pref_.save(&rec);
    esphome::global_preferences->sync();
  }

  std::string load_or_create_ap_pw_() {
    SavedApRecord rec{};
    if (this->ap_pref_.load(&rec) && rec.magic == AP_HASH && rec.version == REC_VER &&
        rec.crc32 == crc32_calc(reinterpret_cast<const uint8_t *>(&rec), offsetof(SavedApRecord, crc32))) {
      rec.password[sizeof(rec.password) - 1] = '\0';
      if (strlen(rec.password) >= 12) {
        std::string out(rec.password);
        wipe(&rec, sizeof(rec));
        return out;
      }
    }
    return this->rotate_ap_pw_locked_();
  }

  std::string rotate_ap_pw_locked_() {
    static const char kAlpha[] = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789";
    std::string pw = random_alpha(16, kAlpha, sizeof(kAlpha) - 1);
    SavedApRecord rec{};
    rec.magic = AP_HASH;
    rec.version = REC_VER;
    strncpy(rec.password, pw.c_str(), sizeof(rec.password) - 1);
    rec.crc32 = crc32_calc(reinterpret_cast<const uint8_t *>(&rec), offsetof(SavedApRecord, crc32));
    this->ap_pref_.save(&rec);
    esphome::global_preferences->sync();
    wipe(&rec, sizeof(rec));
    return pw;
  }

  std::string load_or_create_setup_code_() {
    SavedCodeRecord rec{};
    if (this->sc_pref_.load(&rec) && rec.magic == SC_HASH && rec.version == REC_VER &&
        rec.crc32 == crc32_calc(reinterpret_cast<const uint8_t *>(&rec), offsetof(SavedCodeRecord, crc32))) {
      rec.code[sizeof(rec.code) - 1] = '\0';
      if (strlen(rec.code) == 20) {
        this->setup_code_ = rec.code;
        std::string out = this->setup_code_;
        wipe(&rec, sizeof(rec));
        return out;
      }
    }
    return this->rotate_setup_code_locked_();
  }

  std::string rotate_setup_code_locked_() {
    static const char kCrock[] = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    this->setup_code_ = random_alpha(20, kCrock, sizeof(kCrock) - 1);
    SavedCodeRecord rec{};
    rec.magic = SC_HASH;
    rec.version = REC_VER;
    strncpy(rec.code, this->setup_code_.c_str(), sizeof(rec.code) - 1);
    rec.crc32 = crc32_calc(reinterpret_cast<const uint8_t *>(&rec), offsetof(SavedCodeRecord, crc32));
    this->sc_pref_.save(&rec);
    esphome::global_preferences->sync();
    wipe(&rec, sizeof(rec));
    return this->setup_code_;
  }

  void load_phones_() {
    SavedPhonesRecord rec{};
    if (this->pr_pref_.load(&rec) && rec.magic == PR_HASH && rec.version == REC_VER &&
        rec.crc32 == crc32_calc(reinterpret_cast<const uint8_t *>(&rec), offsetof(SavedPhonesRecord, crc32))) {
      this->phones_ = rec;
    } else {
      memset(&this->phones_, 0, sizeof(this->phones_));
      this->phones_.magic = PR_HASH;
      this->phones_.version = REC_VER;
    }
    wipe(&rec, sizeof(rec));
  }

  bool save_phones_locked_() {
    this->phones_.magic = PR_HASH;
    this->phones_.version = REC_VER;
    this->phones_.reserved = 0;
    this->phones_.crc32 = crc32_calc(reinterpret_cast<const uint8_t *>(&this->phones_),
                                     offsetof(SavedPhonesRecord, crc32));
    const bool ok = this->pr_pref_.save(&this->phones_);
    esphome::global_preferences->sync();
    return ok;
  }

  bool commit_handshake_locked_() {
    const uint8_t kid = this->hs_.key_id;
    if (kid < 1 || kid > MAX_PHONE_SLOTS) return false;
    auto &slot = this->phones_.slots[kid - 1];
    wipe(&slot, sizeof(slot));
    slot.active = 1;
    slot.key_id = kid;
    slot.paired_at_s = esphome::millis() / 1000u;
    strncpy(slot.label, this->hs_.label, sizeof(slot.label) - 1);
    memcpy(slot.pair_key, this->hs_.pair_key, 32);
    const bool ok = this->save_phones_locked_();
    if (!this->hs_.is_ap_mode) {
      this->close_lan_window_locked_();
    }
    wipe(&this->hs_, sizeof(this->hs_));
    this->has_handshake_ = false;
    this->handshake_waiting_wifi_ = false;
    return ok;
  }

  size_t active_phone_count_locked_() const {
    size_t c = 0;
    for (size_t i = 0; i < MAX_PHONE_SLOTS; i++) {
      if (this->phones_.slots[i].active) c++;
    }
    return c;
  }

  int find_free_slot_locked_() const {
    for (size_t i = 0; i < MAX_PHONE_SLOTS; i++) {
      if (!this->phones_.slots[i].active) return static_cast<int>(i);
    }
    return -1;
  }

  Session *find_session_locked_(const uint8_t sid8[8], uint32_t now) {
    for (auto &s : this->sessions_) {
      if (!s.used) continue;
      if (static_cast<int32_t>(now - s.expires_ms) >= 0) {
        wipe(&s, sizeof(s));
        continue;
      }
      if (ct_equal(s.sid8, sid8, 8)) {
        if (s.key_id < 1 || s.key_id > MAX_PHONE_SLOTS || !this->phones_.slots[s.key_id - 1].active) {
          wipe(&s, sizeof(s));
          return nullptr;
        }
        return &s;
      }
    }
    return nullptr;
  }

  void clear_all_sessions_locked_() {
    for (auto &s : this->sessions_) wipe(&s, sizeof(s));
  }

  void close_lan_window_locked_() {
    this->lan_window_open_ = false;
    this->lan_window_expires_ms_ = 0;
    this->lan_window_fails_ = 0;
    if (!this->lan_token_.empty()) {
      wipe(this->lan_token_.data(), this->lan_token_.size());
      this->lan_token_.clear();
    }
  }

  void record_pair_failure_locked_(bool is_ap_mode, uint32_t now) {
    if (!is_ap_mode) {
      this->lan_window_fails_++;
      if (this->lan_window_fails_ >= MAX_PAIR_FAILS) {
        this->close_lan_window_locked_();
        ESP_LOGW(TAG, "LAN pairing window closed after too many failed attempts");
      }
      return;
    }
    this->fail_count_++;
    if (this->fail_count_ >= MAX_PAIR_FAILS) {
      const uint32_t shift = (this->fail_count_ - MAX_PAIR_FAILS) > 4 ? 4 : (this->fail_count_ - MAX_PAIR_FAILS);
      const uint32_t backoff_ms = 15000u << shift;  // 15 s .. 240 s
      this->lockout_until_ms_ = now + backoff_ms;
      ESP_LOGW(TAG, "Initial pairing locked out for %u s after %u failed attempts",
               static_cast<unsigned>(backoff_ms / 1000u), static_cast<unsigned>(this->fail_count_));
    }
  }

  void log_unclaimed_banner_(const std::string &ap_pw, const std::string &code) {
    const std::string ap_ssid = !this->ap_ssid_.empty()
        ? this->ap_ssid_
        : ((esphome::wifi::global_wifi_component != nullptr && esphome::wifi::global_wifi_component->has_ap())
               ? esphome::wifi::global_wifi_component->get_ap().get_ssid().str()
               : (esphome::App.get_name() + "-setup"));
    const std::string host = (!this->hostname_.empty() ? this->hostname_ : esphome::App.get_name()) + ".local";
    const std::string bid = to_hex(this->board_id_, 16);
    const std::string grouped = format_code_grouped(code);
    // Printed ONLY over USB serial while unclaimed so factory tool can print the customer QR card.
    ESP_LOGI(TAG, "UNCLAIMED SETUP AP SSID=%s AP_PW=%s HOST=%s CODE=%s",
             ap_ssid.c_str(), ap_pw.c_str(), host.c_str(), grouped.c_str());
    ESP_LOGI(TAG, "PAIR_QR=ryvo://pair?v=1&mode=ap&id=%s&ap=%s&pw=%s&host=%s&code=%s",
             bid.c_str(), ap_ssid.c_str(), ap_pw.c_str(), host.c_str(), code.c_str());
  }

  std::mutex mu_;
  bool boot_applied_{false};
  uint8_t board_id_[16]{};
  std::string hostname_;
  std::string ap_ssid_;
  std::string setup_code_;
  SavedPhonesRecord phones_{};
  HandshakeState hs_{};
  bool has_handshake_{false};
  bool handshake_waiting_wifi_{false};
  uint64_t pair_wifi_last_seq_{0};
  uint32_t handshake_expires_ms_{0};
  bool lan_window_open_{false};
  uint32_t lan_window_expires_ms_{0};
  uint32_t lan_window_fails_{0};
  std::string lan_token_;
  uint32_t fail_count_{0};
  uint32_t lockout_until_ms_{0};
  Session sessions_[MAX_SESSIONS]{};

  bool btn_down_{false};
  bool btn_warned_{false};
  bool reset_pending_{false};
  uint32_t btn_down_ms_{0};
  uint32_t reboot_at_ms_{0};

  void (*wipe_wifi_cb_)(){nullptr};
  void (*revoked_cb_)(uint8_t){nullptr};

  esphome::ESPPreferenceObject id_pref_{};
  esphome::ESPPreferenceObject ap_pref_{};
  esphome::ESPPreferenceObject sc_pref_{};
  esphome::ESPPreferenceObject pr_pref_{};
};

inline PairingManager &instance() {
  static PairingManager inst;
  return inst;
}

inline void apply_boot_security() { instance().apply_boot_security(); }
inline void sync_hostname() { instance().sync_hostname(); }
inline std::string hostname() { return instance().hostname(); }
inline std::string ap_ssid() { return instance().ap_ssid(); }
inline void init_reset_button() { instance().init_reset_button(); }
inline void tick() { instance().tick(); }
inline void commit_pending_pair() { instance().commit_pending_pair(); }
inline void clear_pending_pair() { instance().clear_pending_pair(); }
inline void set_reset_wipe_cb(void (*cb)()) { instance().set_reset_wipe_cb(cb); }
inline void set_session_revoked_cb(void (*cb)(uint8_t)) { instance().set_session_revoked_cb(cb); }

}  // namespace ryvo_pairing

#endif  // USE_ESP32 && RYVO_PAIRED_ONLY
