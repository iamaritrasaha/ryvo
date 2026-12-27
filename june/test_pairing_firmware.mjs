import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
const pubYaml = fs.readFileSync(path.join(root, 'firmware/nodes/ryvo-room1-public.yaml'), 'utf8');
const otaYaml = fs.readFileSync(path.join(root, 'firmware/modules/ota_update_paired.yaml'), 'utf8');
const pairHdr = fs.readFileSync(path.join(root, 'firmware/modules/ryvo_pairing.h'), 'utf8');
const apiHdr = fs.readFileSync(path.join(root, 'firmware/modules/ryvo_pairing_api.h'), 'utf8');
const otaMetaHdr = fs.readFileSync(path.join(root, 'firmware/modules/ryvo_ota_meta.h'), 'utf8');
const factoryLedHdr = fs.readFileSync(path.join(root, 'firmware/modules/ryvo_factory_led_test.h'), 'utf8');
const relayLedsYaml = fs.readFileSync(path.join(root, 'firmware/modules/relay_leds.yaml'), 'utf8');
const wifiHdr = fs.readFileSync(path.join(root, 'firmware/modules/ryvo_wifi_manager.h'), 'utf8');

// 1. Public paired-only node must have zero secrets, zero web control page, zero Basic Auth, zero captive portal, zero api/native ota.
const pubActive = pubYaml
  .split(/\r?\n/)
  .filter((line) => !line.trimStart().startsWith('#'))
  .join('\n');
assert.ok(!pubActive.includes('!secret'), 'ryvo-room1-public.yaml must contain zero !secret refs');
assert.ok(!/^web_server:/m.test(pubActive), 'web_server: must be removed from paired node');
assert.ok(!/^captive_portal:/m.test(pubActive), 'captive_portal: must be removed from paired node');
assert.ok(!/^api:/m.test(pubActive), 'native api: must be omitted from paired node');
assert.ok(!/^ota:/m.test(pubActive), 'native ota: must be omitted from paired node');
assert.ok(pubActive.includes('RYVO_PAIRED_ONLY=1'), 'RYVO_PAIRED_ONLY flag required');
assert.ok(pubActive.includes('_ryvo'), 'mDNS _ryvo service must be advertised');
assert.ok(!pubActive.includes('setup_code'), 'no hardcoded setup_code allowed');
assert.ok(!pubActive.includes('pair_key'), 'no hardcoded pair_key allowed');

// 2. Paired OTA module omits un-paired web_server upload handler.
assert.ok(!otaYaml.includes('platform: web_server'), 'ota_update_paired.yaml must omit web_server OTA');
assert.ok(otaYaml.includes('verify_ssl: true'), 'GitHub OTA must verify TLS');
assert.ok(otaYaml.includes('update_interval: never'), 'must never poll in background');

// 3. Pairing core enforces per-board random secrets, P-256 ECDH, AES-256-GCM, replay protection, and 10 s GPIO0 reset.
for (const token of [
  'ID_HASH',
  'AP_HASH',
  'SC_HASH',
  'PR_HASH',
  'MBEDTLS_ECP_DP_SECP256R1',
  'esp_aes_gcm_auth_decrypt',
  'esp_aes_gcm_crypt_and_tag',
  'ct_equal',
  'seq <= s->last_seq',
  'GPIO_NUM_0',
  'RESET_HOLD_MS',
  'factory_reset()',
  'MAX_PAIR_FAILS',
  'is_softap_client',
  'commit_pending_pair',
  'clear_pending_pair',
]) {
  assert.ok(pairHdr.includes(token), `ryvo_pairing.h missing required guard/primitive: ${token}`);
}

// 4. API handler rejects non-/ryvo/v1/* paths and verifies SHA-256 before committing OTA.
assert.ok(apiHdr.includes('Ryvo web control is disabled'), 'non-API paths must return disabled notice');
assert.ok(apiHdr.includes('sha256_mismatch'), 'streaming OTA must verify SHA-256');
assert.ok(apiHdr.includes('esp_ota_abort'), 'streaming OTA must abort on verification failure');
assert.ok(apiHdr.includes('esp_ota_set_boot_partition'), 'must set boot partition only after verify');
assert.ok(apiHdr.includes('close_revoked'), 'revoked phone SSE stream must close immediately');
assert.ok(apiHdr.includes('routine_stop'), 'all_off must trigger routine_stop first');
for (const token of [
  'bind_relay_leds',
  'set_relay_led_sync',
  'set_relay_led_brightness',
  'set_relay_led_map',
  'set_relay_led_color',
  'relay_led_unavailable',
  'upd_title',
  'is_newer_semver',
  'downgrade_rejected',
  'ota_signature_invalid',
  'validate_ryvo_image_meta',
  'extract_manifest_ota_fields',
  'current_ryvo_version',
  'current_ryvo_project',
  'set_manifest_url',
  'esp_crt_bundle_attach',
  '.rodata_custom_desc',
  'set_room_name',
  'RYVO_PROTO_VER',
  'RYVO_MIN_APP_VER',
  '/ryvo/v1/pair/wifi',
  'start_server()',
  'HTTPD_STACK_SIZE_BYTES = 16384u',
  'httpd_start(&this->httpd_, &config)',
  'httpd_resp_set_status',
  'http_status_line',
]) {
  assert.ok(apiHdr.includes(token), `ryvo_pairing_api.h missing parity/hardening feature: ${token}`);
}
const pairingYaml = fs.readFileSync(path.join(root, 'firmware/modules/pairing.yaml'), 'utf8');
assert.ok(pairingYaml.includes('ryvo_pairing_api::start_server()'),
  'pairing.yaml must explicitly start WebServerBase HTTP server on port 80');
assert.ok(!apiHdr.includes('ryvo_factory_led'), 'factory LED test must have zero HTTP/API surface');
assert.ok(otaMetaHdr.includes('RYVO_META_MAGIC') && otaMetaHdr.includes('missing_ryvo_metadata'),
  'ryvo_ota_meta.h must enforce Ryvo metadata magic');
assert.ok(pubActive.includes('CONFIG_APP_PROJECT_VER_FROM_CONFIG: "y"'),
  'ryvo-room1-public.yaml must embed Ryvo version into esp_app_desc_t');
assert.ok(pubActive.includes('CONFIG_APP_PROJECT_VER:'),
  'ryvo-room1-public.yaml must set CONFIG_APP_PROJECT_VER');
for (const tok of [
  'UART_NUM_0',
  'has_any_phone()',
  'any_relay_on_',
  'RYVO_FACTORY_LED_TEST ',
  'COLOR=RED',
  'COLOR=GREEN',
  'COLOR=BLUE',
  'FACTORY_LED_TEST DONE',
]) {
  assert.ok(factoryLedHdr.includes(tok), `ryvo_factory_led_test.h missing required guard/phase: ${tok}`);
}
assert.ok(!factoryLedHdr.includes('turn_on') && !factoryLedHdr.includes('turn_off'),
  'factory LED test must never switch any relay');
assert.ok(relayLedsYaml.includes('relay_led_factory_test_active'),
  'relay_leds.yaml must yield to transient factory LED test');
// Card-preserving 10 s reset: factory_reset must NOT call rotate_ap_pw_locked_ or rotate_setup_code_locked_.
const resetBody = pairHdr.slice(pairHdr.indexOf('void factory_reset()'), pairHdr.indexOf('void schedule_reboot('));
assert.ok(!resetBody.includes('rotate_ap_pw_locked_'), '10s reset must keep printed card SoftAP password');
assert.ok(!resetBody.includes('rotate_setup_code_locked_'), '10s reset must keep printed card setup code');
// Signed OTA + rollback enabled, anti-rollback eFuses stay OFF.
assert.ok(pubActive.includes('signed_ota_verification:'), 'signed_ota_verification must be enabled');
assert.ok(pubActive.includes('minimum_chip_revision: "3.0"'), 'must require ESP32 rev 3.0+ for RSA-3072');
assert.ok(pubActive.includes('CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE: "y"'), 'rollback must be enabled');
assert.ok(!pubActive.includes('CONFIG_BOOTLOADER_APP_ANTI_ROLLBACK'), 'anti-rollback eFuses must stay off');
assert.ok(pubActive.includes('relay_leds.yaml'), 'sell build must include relay_leds.yaml');
assert.ok(pubActive.includes('pairing_relay_leds.yaml'), 'sell build must bind relay LEDs');
assert.ok(pubActive.includes('https://github.com/iamaritrasaha/ryvo/releases/latest/download/manifest.json'));
const ledBindYaml = fs.readFileSync(path.join(root, 'firmware/modules/pairing_relay_leds.yaml'), 'utf8');
assert.ok(ledBindYaml.includes('bind_relay_leds'), 'pairing_relay_leds.yaml must bind Relay LED entities');
assert.ok(ledBindYaml.includes('ryvo_factory_led_test.h'), 'pairing_relay_leds.yaml must wire factory LED test');
assert.ok(!ledBindYaml.match(/GPIO\d+/), 'pairing_relay_leds.yaml must not invent a GPIO pin');

// 5. Wi-Fi manager skips SETUP_HTML & HTTP routes when RYVO_PAIRED_ONLY is defined.
assert.ok(wifiHdr.includes('#ifndef RYVO_PAIRED_ONLY'), 'ryvo_wifi_manager.h must gate HTTP/SETUP_HTML under RYVO_PAIRED_ONLY');
assert.ok(wifiHdr.includes('clear_saved_wifi'), 'ryvo_wifi_manager.h must provide clear_saved_wifi for reset');
assert.ok(wifiHdr.includes('if (!this->persist_verified_(cand_copy))'), 'ryvo_wifi_manager.h must handle persist_verified_ failure');
assert.ok(wifiHdr.includes('begin_restore_("storage_error", now)'), 'ryvo_wifi_manager.h must restore on storage_error');
assert.ok(wifiHdr.includes('this->prev_sta_ = esphome::wifi::WiFiAP{};'), 'clear_saved_wifi must clear prev_sta_');

// 6. Audit hardening checks (deadlock, SSE nonce, redirects, DoS, sockets, validation, bounds).
assert.ok(pairHdr.includes('next_sse_seq'), 'ryvo_pairing.h must track monotonic per-session SSE sequence');
assert.ok(pairHdr.includes('alloc_sse_seq'), 'ryvo_pairing.h must allocate SSE sequence atomically from session');
assert.ok(pairHdr.includes('bool verified{false}'), 'ryvo_pairing.h must track verified sessions');
assert.ok(pairHdr.includes('MAX_UNVERIFIED_SESSIONS'), 'ryvo_pairing.h must cap unverified sessions against eviction DoS');
assert.ok(pairHdr.includes('PhoneSlot backup = slot;'), 'revoke_phone must roll back slot if NVS save fails');
const revokeBody = pairHdr.slice(pairHdr.indexOf('bool revoke_phone('), pairHdr.indexOf('bool pair_start('));
assert.ok(revokeBody.indexOf('revoked_cb = this->revoked_cb_;') < revokeBody.indexOf('if (revoked_cb != nullptr)'),
  'revoke_phone must invoke revoked_cb_ outside mu_ lock');
assert.ok(pairHdr.includes('getsockname(fd'), 'is_softap_client must verify local socket IP matches WIFI_AP_DEF');
assert.ok(pairHdr.includes('WIFI_AP_DEF'), 'is_softap_client must check WIFI_AP_DEF netif');
assert.ok(pairHdr.includes('handshake_expires_ms_) < 0'), 'pair_start must reject fresh non-expired handshake');
assert.ok(pairHdr.includes('if (cp == 0) return false;'), 'json_get_string must reject \\u0000');

for (const token of [
  'open_https_following_redirects_',
  'resolve_redirect_url',
  'HTTP_EVENT_ON_HEADER',
  'disable_auto_redirect = true',
  'MAX_SSE_CLIENTS = 3',
  'config.max_open_sockets = 5',
  'OTA_TASK_STACK_BYTES = 16384u',
  'MAX_JSON_RECV_TIMEOUTS = 3',
  'MAX_OTA_RECV_TIMEOUTS = 12',
  'httpd_queue_work',
  'httpd_sess_get_ctx',
  'httpd_socket_send',
  'cached_state_json_',
  'pending_ota_ui_',
  'pending_cmds_',
  'BusyGuard',
  'invalid_key_id',
  'write_failed',
  'invalid_switch_names',
  'std::isfinite',
  'UINT64_MAX - d',
  '\"chipFamily\"',
  'MAX_MANIFEST_BODY',
  'val.size() > 255',
  'has_control_chars(val)',
]) {
  assert.ok(apiHdr.includes(token), `ryvo_pairing_api.h missing audit fix: ${token}`);
}
assert.ok(!apiHdr.includes('Access-Control-Allow-Origin'), 'ryvo_pairing_api.h must not send wildcard CORS header');
assert.ok(!apiHdr.includes('h_opt'), 'ryvo_pairing_api.h must remove unused OPTIONS handler');
assert.ok(pubActive.includes('CONFIG_LWIP_MAX_SOCKETS: "16"'), 'ryvo-room1-public.yaml must raise CONFIG_LWIP_MAX_SOCKETS');
assert.ok(ledBindYaml.includes('priority: -99'), 'pairing_relay_leds.yaml must bind LEDs before HTTP server starts at -100');
assert.ok(factoryLedHdr.includes('out->size() < 8'), 'ryvo_factory_led_test.h must bounds-check strip size before indexing');

const ryvoCardPy = fs.readFileSync(path.join(root, 'tools/ryvo_card.py'), 'utf8');
const makeRelPy = fs.readFileSync(path.join(root, 'tools/make_release.py'), 'utf8');
const factProvPy = fs.readFileSync(path.join(root, 'tools/factory_provision.py'), 'utf8');
assert.ok(ryvoCardPy.includes('args.skip_led_test and not args.pending_led'), 'ryvo_card.py must guard --skip-led-test');
assert.ok(makeRelPy.includes('MAX_OTA_APP_SIZE = 0x1C0000') && makeRelPy.includes('validate_artifact_metadata'),
  'make_release.py must validate metadata and OTA size cap');
assert.ok(factProvPy.includes('m_version != version'), 'factory_provision.py must cross-check RYMT vs esp_app_desc_t version');

console.log('test_pairing_firmware: PASS');
