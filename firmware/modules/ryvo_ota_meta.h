#pragma once
// =====================================================================
// Ryvo immutable image metadata & shared OTA version/project validator
// =====================================================================
// Embedded in ESP-IDF's `.rodata_custom_desc` section immediately after
// `esp_app_desc_t` (file offset 24 + 8 + 256 = 288). Used by BOTH:
//   - streaming local uploads (`POST /ryvo/v1/update`)
//   - GitHub Releases HTTPS manifest OTA (`update_install`)
// so every update path checks Ryvo's own `project_name` and `version`,
// never ESPHome's runtime version or node name.
// =====================================================================

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

namespace ryvo_ota_meta {

static constexpr uint32_t ESP_APP_DESC_MAGIC = 0xABCD5432u;
static constexpr size_t ESP_IMAGE_HEADER_LEN = 24;
static constexpr size_t ESP_SEGMENT_HEADER_LEN = 8;
static constexpr size_t ESP_APP_DESC_LEN = 256;
static constexpr size_t ESP_APP_DESC_OFFSET = ESP_IMAGE_HEADER_LEN + ESP_SEGMENT_HEADER_LEN;         // 32
static constexpr size_t RYVO_META_OFFSET = ESP_APP_DESC_OFFSET + ESP_APP_DESC_LEN;                  // 288

static constexpr uint32_t RYVO_META_MAGIC = 0x52594D54u;  // "RYMT"
static constexpr uint16_t RYVO_META_VER = 1;

struct __attribute__((packed)) RyvoImageMeta {
  uint32_t magic;
  uint16_t meta_version;
  uint16_t proto_ver;
  char project_name[32];
  char project_version[32];
};

static_assert(sizeof(RyvoImageMeta) == 72, "RyvoImageMeta size mismatch");
static constexpr size_t APP_HEADER_PROBE_LEN = RYVO_META_OFFSET + sizeof(RyvoImageMeta);            // 360

inline bool parse_semver(const std::string &s, uint32_t &maj, uint32_t &min, uint32_t &pat) {
  maj = min = pat = 0;
  size_t i = 0;
  if (i < s.size() && (s[i] == 'v' || s[i] == 'V')) i++;
  uint32_t parts[3]{0, 0, 0};
  for (int p = 0; p < 3; p++) {
    if (i >= s.size() || s[i] < '0' || s[i] > '9') return false;
    uint64_t val = 0;
    while (i < s.size() && s[i] >= '0' && s[i] <= '9') {
      val = val * 10u + static_cast<uint64_t>(s[i] - '0');
      if (val > 999999u) return false;
      i++;
    }
    parts[p] = static_cast<uint32_t>(val);
    if (p < 2) {
      if (i >= s.size() || s[i] != '.') return false;
      i++;
    }
  }
  if (i != s.size()) return false;
  maj = parts[0];
  min = parts[1];
  pat = parts[2];
  return true;
}

inline bool is_newer_semver(const std::string &incoming, const std::string &current) {
  uint32_t ia = 0, ib = 0, ic = 0, ca = 0, cb = 0, cc = 0;
  if (!parse_semver(incoming, ia, ib, ic) || !parse_semver(current, ca, cb, cc)) return false;
  if (ia != ca) return ia > ca;
  if (ib != cb) return ib > cb;
  return ic > cc;
}

inline std::string read_cstr_bounded(const uint8_t *src, size_t max_len) {
  size_t n = 0;
  while (n < max_len && src[n] != '\0') n++;
  return std::string(reinterpret_cast<const char *>(src), n);
}

inline bool validate_ryvo_image_meta(const uint8_t *hdr, size_t hdr_len,
                                     const std::string &expected_project,
                                     const std::string &current_version,
                                     int &err_code_out, std::string &err_out) {
  err_code_out = 0;
  err_out.clear();

  if (hdr == nullptr || hdr_len < APP_HEADER_PROBE_LEN || hdr[0] != 0xE9) {
    err_code_out = 400;
    err_out = "invalid_image_header";
    return false;
  }

  uint32_t app_magic = 0;
  memcpy(&app_magic, hdr + ESP_APP_DESC_OFFSET, sizeof(app_magic));
  if (app_magic != ESP_APP_DESC_MAGIC) {
    err_code_out = 400;
    err_out = "invalid_image_header";
    return false;
  }

  RyvoImageMeta meta{};
  memcpy(&meta, hdr + RYVO_META_OFFSET, sizeof(meta));
  if (meta.magic != RYVO_META_MAGIC || meta.meta_version != RYVO_META_VER) {
    err_code_out = 400;
    err_out = "missing_ryvo_metadata";
    return false;
  }

  const std::string inc_proj = read_cstr_bounded(reinterpret_cast<const uint8_t *>(meta.project_name),
                                                 sizeof(meta.project_name));
  const std::string inc_ver = read_cstr_bounded(reinterpret_cast<const uint8_t *>(meta.project_version),
                                                sizeof(meta.project_version));
  const std::string app_desc_ver = read_cstr_bounded(hdr + ESP_APP_DESC_OFFSET + 16, 32);

  if (inc_proj.empty() || (!expected_project.empty() && inc_proj != expected_project)) {
    err_code_out = 400;
    err_out = "wrong_project";
    return false;
  }

  if (inc_ver.empty() || inc_ver != app_desc_ver) {
    err_code_out = 400;
    err_out = "invalid_image_header";
    return false;
  }

  if (!is_newer_semver(inc_ver, current_version)) {
    err_code_out = 409;
    err_out = "downgrade_rejected";
    return false;
  }

  return true;
}

}  // namespace ryvo_ota_meta
