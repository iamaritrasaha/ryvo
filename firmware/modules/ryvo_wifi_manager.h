#pragma once
// =====================================================================
// Ryvo transactional Wi-Fi provisioning & scan handler (ESP32, ESP-IDF)
// =====================================================================
// Wraps ESPHome's single WiFiComponent instead of creating a second
// Wi-Fi manager:
//   - Authenticated HTTP routes registered via WebServerBase::add_handler
//     (automatically wrapped in AuthMiddlewareHandler / HTTP Basic Auth).
//   - Full AP scan via esp_wifi_scan_start (coex_background_scan when STA
//     is connected) + keep_scan_results(true) so ESPHome retains all APs.
//   - Transactional credential changes: candidate credentials are tried
//     in RAM ONLY. NVS is written ONLY after ESPHome reports connected,
//     the connected SSID matches the candidate, and a valid IPv4 is held.
//   - Fixed-hash NVS record ("RYW1" + CRC32) survives firmware recompiles;
//     global_wifi_component->save_wifi_sta() is kept in sync ONLY after
//     verification succeeds.
//   - Failure or cancel restores the previous working WiFiAP in RAM and
//     leaves NVS untouched. Existing fallback AP + captive portal stay
//     enabled with reboot_timeout: 0s.
//   - Passwords are NEVER returned in HTTP responses, SSE, errors, or logs.
// =====================================================================

#ifdef USE_ESP32

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#include <esp_err.h>
#include <esp_event.h>
#include <esp_netif.h>
#include <esp_wifi.h>

#include "esphome/components/network/ip_address.h"
#include "esphome/components/web_server_base/web_server_base.h"
#include "esphome/components/wifi/wifi_component.h"
#ifdef USE_CAPTIVE_PORTAL
#include "esphome/components/captive_portal/captive_portal.h"
#endif
#include "esphome/core/application.h"
#include "esphome/core/hal.h"
#include "esphome/core/log.h"
#include "esphome/core/preferences.h"

namespace ryvo_wifi {

// Mobile-first onboarding page served ONLY while the captive portal / fallback AP is active.
// Matches Ryvo's visual tokens and talks exclusively to /setup/* (which share ryvo_wifi::Manager).
static const char SETUP_HTML[] PROGMEM = R"rawliteral(<!DOCTYPE html>
<html lang="en"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>Ryvo · Wi-Fi Setup</title>
<style>
:root{--bg:#f3f0ea;--sub:#e9e4db;--card:#fbfaf7;--ink:#1a1816;--ink2:#57524a;--ink3:#837c71;--line:#d6cfc3;--acc:#d4551f;--accS:rgba(212,85,31,.11);--ok:#1b7352;--okS:rgba(27,115,82,.12);--err:#b42318;--errS:#fef2f1;--warn:#a65400}
@media(prefers-color-scheme:dark){:root{--bg:#10110f;--sub:#161815;--card:#171916;--ink:#f1eee8;--ink2:#b4aea3;--ink3:#7f7a71;--line:#2b2f29;--acc:#f07b3f;--accS:rgba(240,123,63,.14);--ok:#4cc38a;--okS:rgba(76,195,138,.13);--err:#ff7b72;--errS:#2c1514;--warn:#e8a449}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--ink);font:14px/1.45 ui-sans-serif,system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;padding:16px}
.wrap{max-width:440px;margin:0 auto;display:flex;flex-direction:column;gap:14px}
.hdr{display:flex;align-items:center;justify-content:space-between;padding:4px 2px}
.wm{font-size:18px;font-weight:800;letter-spacing:.14em}
.badge{font-size:11px;font-weight:700;padding:4px 10px;border-radius:999px;background:var(--accS);color:var(--acc)}
.card{background:var(--card);border:1px solid var(--line);border-radius:16px;padding:16px;display:flex;flex-direction:column;gap:11px}
h1{font-size:17px;margin:0}
.muted{font-size:12.5px;color:var(--ink3);margin:0}
.steps{display:grid;grid-template-columns:repeat(3,1fr);gap:6px;font-size:11px;font-weight:700;color:var(--ink3);text-align:center}
.steps span{padding:6px 4px;border-radius:9px;background:var(--sub)}
.steps .on{background:var(--accS);color:var(--acc)}
.row{display:flex;gap:8px;align-items:center}
.btn{flex:1;height:40px;border-radius:10px;border:1px solid var(--line);background:var(--bg);color:var(--ink);font:inherit;font-size:13px;font-weight:600;cursor:pointer;padding:0 14px}
.btn.pri{border:0;background:var(--acc);color:#fff}
.btn.sm{flex:0 0 auto;height:38px}
.btn:disabled{opacity:.55;cursor:not-allowed}
.field{width:100%;height:40px;padding:0 12px;border-radius:10px;border:1px solid var(--line);background:var(--bg);color:var(--ink);font:inherit;font-size:14px}
.list{display:flex;flex-direction:column;gap:6px;max-height:220px;overflow-y:auto}
.net{display:flex;justify-content:space-between;align-items:center;gap:8px;padding:9px 11px;border-radius:10px;border:1px solid var(--line);background:var(--bg);color:var(--ink);font:inherit;text-align:left;cursor:pointer}
.net.sel{border-color:var(--acc);background:var(--accS)}
.net b{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.net small{color:var(--ink3);white-space:nowrap;font-family:ui-monospace,Menlo,monospace;font-size:11px}
.chk{display:flex;align-items:center;gap:8px;font-size:12.5px;color:var(--ink2)}
.msg{font-size:12.5px;padding:9px 11px;border-radius:10px;background:var(--sub);color:var(--ink2);display:none}
.msg.show{display:block}
.msg.ok{background:var(--okS);color:var(--ok)}
.msg.err{background:var(--errS);color:var(--err)}
.msg.warn{background:var(--accS);color:var(--warn)}
.next{display:none;flex-direction:column;gap:6px;padding:11px;border-radius:12px;background:var(--okS);color:var(--ok);font-size:13px}
.next.show{display:flex}
.next a{color:inherit;font-weight:700;word-break:break-all}
.pw{display:grid;grid-template-columns:1fr auto;gap:8px}
</style></head><body>
<div class="wrap">
  <div class="hdr"><span class="wm">RYVO</span><span class="badge" id="bdg">Wi-Fi Setup</span></div>
  <div class="card">
    <div class="steps"><span id="st1" class="on">1. Choose</span><span id="st2">2. Connect</span><span id="st3">3. Open Ryvo</span></div>
    <h1>Connect Ryvo to Wi-Fi</h1>
    <p class="muted" id="sub">Select your Wi-Fi network below. New credentials are saved only after Ryvo verifies a real connection.</p>
    <div class="row">
      <button class="btn" id="scanBtn" type="button">Scan Networks</button>
      <button class="btn sm" id="cancelBtn" type="button" style="display:none">Cancel</button>
    </div>
    <div class="list" id="list"></div>
    <input class="field" id="ssid" maxlength="32" autocomplete="off" placeholder="Network name (SSID)" aria-label="Network name">
    <label class="chk"><input type="checkbox" id="hid"> Hidden network</label>
    <div class="pw">
      <input class="field" id="pwd" type="password" maxlength="64" autocomplete="new-password" placeholder="Password (blank for open)" aria-label="Wi-Fi password">
      <button class="btn sm" id="eye" type="button">Show</button>
    </div>
    <button class="btn pri" id="goBtn" type="button">Connect</button>
    <div class="msg" id="msg"></div>
    <div class="next" id="next"></div>
  </div>
  <p class="muted" style="text-align:center">Passwords are never saved in your browser or shown after connecting. If setup fails, this hotspot stays active so you can retry.</p>
</div>
<script>
(function(){
var $=function(i){return document.getElementById(i)},lockSel=false,busy=false,mdns="",apSsid="";
var ERR={wrong_password:"Password rejected. Check the password and try again.",network_not_found:"Network not found. Make sure it is in range or tick Hidden network.",timeout:"Connection timed out waiting for an IP address.",connect_failed:"Could not connect. Try again.",invalid_ssid:"Enter a valid network name (1-32 bytes).",invalid_password_length:"Password must be 8-64 characters, or blank for an open network.",scan_failed:"Could not scan networks right now.",scan_timeout:"Scan timed out. Try again.",busy:"Already connecting to a network.",cancelled:"Cancelled."};
function setMsg(t,k){var m=$("msg");m.textContent=t||"";m.className="msg"+(t?" show "+(k||""):"");}
function setStep(n){$("st1").className=n===1?"on":"";$("st2").className=n===2?"on":"";$("st3").className=n===3?"on":"";}
function showNext(ip,target){
  var box=$("next");box.textContent="";
  var t=document.createElement("div");
  t.textContent=ip?"Connected to \""+target+"\" ("+ip+"). Switch your phone back to that Wi-Fi, then open Ryvo:":"If Ryvo joined \""+target+"\", switch your phone back to that Wi-Fi and open:";
  box.appendChild(t);
  var url=mdns?"http://"+mdns+"/":(ip?"http://"+ip+"/":"");
  if(url){var a=document.createElement("a");a.href=url;a.textContent=url;box.appendChild(a);}
  if(ip&&mdns){var a2=document.createElement("a");a2.href="http://"+ip+"/";a2.textContent="http://"+ip+"/";box.appendChild(a2);}
  var h=document.createElement("div");h.style.fontSize="12px";h.textContent="If it did not connect, rejoin \""+(apSsid||"ryvo-room1-fallback")+"\" and open http://192.168.4.1/.";box.appendChild(h);
  box.className="next show";setStep(3);
}
function loadStatus(){
  return fetch("/setup/status",{cache:"no-store"}).then(function(r){return r.json()}).then(function(d){
    if(d.mdns)mdns=d.mdns;if(d.ap_ssid)apSsid=d.ap_ssid;
    if(d.has_saved&&d.saved_ssid){$("sub").textContent="Saved network \""+d.saved_ssid+"\" is currently unreachable. Pick another network or retry once the router is back.";}
    return d;
  }).catch(function(){return null});
}
function renderList(nets,hidCnt){
  var l=$("list");l.textContent="";
  nets.forEach(function(n){
    var b=document.createElement("button");b.type="button";b.className="net"+($("ssid").value.trim()===n.ssid?" sel":"");
    var nm=document.createElement("b");nm.textContent=n.ssid;
    var mt=document.createElement("small");mt.textContent=n.rssi+" dBm · "+(n.lock?"WPA":"Open");
    b.append(nm,mt);
    b.onclick=function(){$("ssid").value=n.ssid;$("hid").checked=false;lockSel=!!n.lock;$("pwd").placeholder=lockSel?"Enter Wi-Fi password":"Open network (blank)";$("pwd").focus();renderList(nets,hidCnt);};
    l.appendChild(b);
  });
  if(hidCnt>0){var p=document.createElement("p");p.className="muted";p.textContent=hidCnt+" hidden network(s) detected. Tick Hidden network to enter manually.";l.appendChild(p);}
}
function scan(){
  if(busy)return;
  $("scanBtn").disabled=true;setMsg("Scanning nearby networks…","warn");
  fetch("/setup/scan",{method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded"},body:""})
    .then(function(r){return r.json()})
    .then(function(r){if(!r.ok)throw r.error||"scan_failed";pollScan(Date.now()+20000);})
    .catch(function(e){$("scanBtn").disabled=false;setMsg(ERR[e]||"Scan failed. Try again.","err");});
}
function pollScan(end){
  if(Date.now()>end){$("scanBtn").disabled=false;setMsg(ERR.scan_timeout,"err");return;}
  setTimeout(function(){
    fetch("/setup/scan",{cache:"no-store"}).then(function(r){return r.json()}).then(function(d){
      renderList(d.networks||[],d.hidden_count||0);
      if(d.scanning){pollScan(end);return;}
      $("scanBtn").disabled=false;
      if(d.error){setMsg(ERR[d.error]||"Scan failed.","err");return;}
      setMsg((d.networks||[]).length?"Select a network above or enter one manually.":"No visible networks found.","ok");
    }).catch(function(){pollScan(end);});
  },1200);
}
function connect(){
  var ssid=$("ssid").value.trim(),pwd=$("pwd").value,hid=$("hid").checked;
  $("pwd").value="";$("pwd").type="password";$("eye").textContent="Show";
  if(!ssid){setMsg(ERR.invalid_ssid,"err");return;}
  if(pwd.length>0&&pwd.length<8){setMsg(ERR.invalid_password_length,"err");return;}
  if(lockSel&&!hid&&!pwd.length){setMsg("This network is secured. Enter its password.","err");return;}
  busy=true;$("goBtn").disabled=true;$("scanBtn").disabled=true;$("cancelBtn").style.display="inline-block";$("next").className="next";
  setStep(2);setMsg("Connecting Ryvo to \""+ssid+"\"…","warn");
  var body="ssid="+encodeURIComponent(ssid)+"&password="+encodeURIComponent(pwd)+"&hidden="+(hid?"1":"0");
  fetch("/setup/connect",{method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded"},body:body})
    .then(function(r){return r.json().then(function(d){return{ok:r.ok,d:d}})})
    .then(function(x){if(!x.ok)throw (x.d&&x.d.error)||"connect_failed";pollConn(ssid,Date.now()+45000,0);})
    .catch(function(e){busy=false;$("goBtn").disabled=false;$("scanBtn").disabled=false;$("cancelBtn").style.display="none";setStep(1);setMsg(ERR[e]||"Could not start connection.","err");});
}
function pollConn(target,end,miss){
  if(Date.now()>end){busy=false;$("goBtn").disabled=false;$("scanBtn").disabled=false;$("cancelBtn").style.display="none";setMsg("Still waiting. Check below or retry.","warn");showNext("",target);return;}
  setTimeout(function(){
    fetch("/setup/status",{cache:"no-store"}).then(function(r){return r.json()}).then(function(d){
      if(d.mdns)mdns=d.mdns;if(d.ap_ssid)apSsid=d.ap_ssid;
      if(d.state==="connecting"||d.state==="restoring"){pollConn(target,end,0);return;}
      busy=false;$("goBtn").disabled=false;$("scanBtn").disabled=false;$("cancelBtn").style.display="none";
      if(d.last_result==="connected"&&d.connected&&d.ssid===target){setMsg("Connected and saved on Ryvo!","ok");showNext(d.ip||"",target);return;}
      if(d.last_result==="failed"){setStep(1);setMsg(ERR[d.error]||"Connection failed. Try again.","err");return;}
      pollConn(target,end,0);
    }).catch(function(){
      miss++;if(miss>=3){busy=false;$("goBtn").disabled=false;$("scanBtn").disabled=false;$("cancelBtn").style.display="none";setMsg("Setup hotspot closed after joining \""+target+"\" (or lost connection).","warn");showNext("",target);return;}
      pollConn(target,end,miss);
    });
  },1500);
}
$("scanBtn").onclick=scan;$("goBtn").onclick=connect;
$("cancelBtn").onclick=function(){fetch("/setup/cancel",{method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded"},body:""});};
$("ssid").oninput=function(){lockSel=false;};
$("eye").onclick=function(){var p=$("pwd"),s=p.type==="password";p.type=s?"text":"password";$("eye").textContent=s?"Hide":"Show";};
loadStatus().then(scan);
})();
</script></body></html>)rawliteral";

static const char *const TAG = "ryvo_wifi";
static constexpr uint32_t PREF_HASH = 0x52595731UL;  // "RYW1"
static constexpr uint32_t PREF_MAGIC = 0x52595731UL;
static constexpr uint16_t PREF_VERSION = 1;
static constexpr uint16_t FLAG_HIDDEN = 1;
static constexpr size_t MAX_SCAN_RESULTS = 24;
static constexpr uint32_t CONNECT_DELAY_MS = 400;       // let HTTP 202 flush before disconnecting
static constexpr uint32_t CONNECT_TIMEOUT_MS = 25000;   // candidate verification window
static constexpr uint32_t RESTORE_TIMEOUT_MS = 20000;   // rollback wait window
static constexpr uint32_t SCAN_TIMEOUT_MS = 15000;
static constexpr uint32_t SCAN_READ_DELAY_MS = 220;     // let WiFiComponent::loop() populate scan_result_

struct SavedWifiRecord {
  uint32_t magic;
  uint16_t version;
  uint16_t flags;
  char ssid[33];
  char password[65];
  uint32_t crc32;
};

struct ScanEntry {
  std::string ssid;
  int8_t rssi;
  bool lock;
  uint8_t channel;
};

enum class Phase : uint8_t {
  IDLE = 0,
  CONNECT_PENDING,
  CONNECT_TRYING,
  RESTORING,
};

struct Candidate {
  char ssid[33];
  char password[65];
  bool hidden;
};

static inline uint32_t calc_crc32(const uint8_t *data, size_t len) {
  uint32_t crc = 0xFFFFFFFFUL;
  for (size_t i = 0; i < len; i++) {
    crc ^= data[i];
    for (int b = 0; b < 8; b++) {
      crc = (crc >> 1) ^ (0xEDB88320UL & (-(int32_t) (crc & 1U)));
    }
  }
  return ~crc;
}

static inline void wipe_bytes(void *ptr, size_t len) {
  volatile uint8_t *p = reinterpret_cast<volatile uint8_t *>(ptr);
  while (len--) *p++ = 0;
}

static inline bool has_control_chars(const std::string &s) {
  for (unsigned char c : s) {
    if (c < 0x20 || c == 0x7F) return true;
  }
  return false;
}

static inline const char *http_status_line(int code) {
  switch (code) {
    case 200:
      return "200 OK";
    case 202:
      return "202 Accepted";
    case 400:
      return "400 Bad Request";
    case 404:
      return "404 Not Found";
    case 409:
      return "409 Conflict";
    case 503:
      return "503 Service Unavailable";
    default:
      return "500 Internal Server Error";
  }
}

static inline void send_json_response(esphome::web_server_idf::AsyncWebServerRequest *request, int code,
                                      const std::string &body) {
  // ESPHome's web_server_idf init_response_() maps unknown codes (202, 400, 503) to 500.
  // Start with 200 and override the exact HTTP status line via ESP-IDF directly.
  auto *resp = request->beginResponse(200, "application/json", body);
  httpd_resp_set_status(*request, http_status_line(code));
  resp->addHeader("Cache-Control", "no-store");
  request->send(resp);
}

static inline void append_json_escaped(std::string &out, const char *s, size_t len) {
  for (size_t i = 0; i < len; i++) {
    const unsigned char c = static_cast<unsigned char>(s[i]);
    switch (c) {
      case '"':
        out.append("\\\"");
        break;
      case '\\':
        out.append("\\\\");
        break;
      case '\b':
        out.append("\\b");
        break;
      case '\f':
        out.append("\\f");
        break;
      case '\n':
        out.append("\\n");
        break;
      case '\r':
        out.append("\\r");
        break;
      case '\t':
        out.append("\\t");
        break;
      default:
        if (c < 0x20) {
          char buf[7];
          snprintf(buf, sizeof(buf), "\\u%04x", c);
          out.append(buf);
        } else {
          out.push_back(static_cast<char>(c));
        }
        break;
    }
  }
}

static inline void append_json_escaped(std::string &out, const std::string &s) {
  append_json_escaped(out, s.c_str(), s.size());
}

static inline bool is_auth_disconnect_reason(uint8_t reason) {
  switch (reason) {
    case WIFI_REASON_AUTH_EXPIRE:
    case WIFI_REASON_MIC_FAILURE:
    case WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT:
    case WIFI_REASON_AUTH_FAIL:
    case WIFI_REASON_HANDSHAKE_TIMEOUT:
    case WIFI_REASON_NO_AP_FOUND_W_COMPATIBLE_SECURITY:
    case WIFI_REASON_NO_AP_FOUND_IN_AUTHMODE_THRESHOLD:
      return true;
    default:
      return false;
  }
}

static inline std::string first_ipv4_string() {
  if (esphome::wifi::global_wifi_component == nullptr) return "";
  auto ips = esphome::wifi::global_wifi_component->wifi_sta_ip_addresses();
  char buf[esphome::network::IP_ADDRESS_BUFFER_SIZE];
  for (auto &ip : ips) {
    if (ip.is_set() && ip.is_ip4()) {
      ip.str_to(buf);
      if (buf[0] != '\0' && strcmp(buf, "0.0.0.0") != 0) {
        return std::string(buf);
      }
    }
  }
  return "";
}

class Manager {
 public:
  // Registered at on_boot priority 600 (ahead of WebServer::setup and CaptivePortal::start)
  // so that:
  //   1. While the fallback AP captive portal is active, Ryvo's onboarding UI and
  //      transactional /wifisave interceptor take precedence over stock CaptivePortal.
  //   2. Authenticated /ryvo/wifi/* routes (wrapped in AuthMiddlewareHandler) ALSO sit
  //      ahead of CaptivePortal so they return 401 instead of falling through to portal HTML.
  void register_early() {
    if (this->early_registered_) return;
    this->early_registered_ = true;
#ifndef RYVO_PAIRED_ONLY
    if (esphome::web_server_base::global_web_server_base != nullptr) {
      esphome::web_server_base::global_web_server_base->add_handler_without_auth(&this->setup_handler_);
      esphome::web_server_base::global_web_server_base->add_handler(&this->http_handler_);
      ESP_LOGI(TAG, "Onboarding portal, /wifisave interceptor & authenticated /ryvo/wifi/* registered");
    }
#endif
  }

  void set_callbacks(void (*on_commit)(), void (*on_clear)()) {
    this->on_commit_cb_ = on_commit;
    this->on_clear_cb_ = on_clear;
  }

  void clear_saved_wifi() {
    SavedWifiRecord blank{};
    this->pref_.save(&blank);
    esphome::global_preferences->sync();
    auto *wifi = esphome::wifi::global_wifi_component;
    if (wifi != nullptr) {
      wifi->save_wifi_sta("", "");
      wifi->clear_sta();
      if (wifi->has_ap()) {
        wifi->set_ap_timeout(1);
      }
    }
    esp_wifi_disconnect();
    std::lock_guard<std::mutex> lock(this->mu_);
    wipe_bytes(&this->candidate_, sizeof(this->candidate_));
    this->prev_sta_ = esphome::wifi::WiFiAP{};
    this->has_saved_ = false;
    this->saved_ssid_.clear();
    this->target_ssid_.clear();
    this->phase_ = Phase::IDLE;
    this->error_.clear();
    this->last_result_.clear();
  }

  void init() {
    if (this->initialized_) return;
    this->initialized_ = true;
    this->register_early();

    this->pref_ = esphome::global_preferences->make_preference<SavedWifiRecord>(PREF_HASH, true);

    if (esphome::wifi::global_wifi_component != nullptr) {
      esphome::wifi::global_wifi_component->set_keep_scan_results(true);
      this->restore_saved_on_boot_();
      // Fresh device with NO saved NVS credentials and NO configured STA SSID:
      // bring up the fallback AP + onboarding captive portal immediately instead of waiting 90s.
      // When credentials DO exist, leave ap_timeout untouched so normal boots connect directly.
      auto *wifi = esphome::wifi::global_wifi_component;
      const bool no_creds = !this->has_saved_ && (!wifi->has_sta() || wifi->get_sta().get_ssid().empty());
      if (no_creds && wifi->has_ap()) {
        wifi->set_ap_timeout(1);
        ESP_LOGI(TAG, "No Wi-Fi credentials found; activating fallback setup AP immediately");
      }
    }

    esp_event_handler_instance_register(WIFI_EVENT, WIFI_EVENT_SCAN_DONE, &Manager::event_trampoline_, this,
                                        &this->scan_evt_inst_);
    esp_event_handler_instance_register(WIFI_EVENT, WIFI_EVENT_STA_DISCONNECTED, &Manager::event_trampoline_, this,
                                        &this->disc_evt_inst_);
    esp_event_handler_instance_register(WIFI_EVENT, WIFI_EVENT_AP_STACONNECTED, &Manager::event_trampoline_, this,
                                        &this->ap_conn_evt_inst_);
    esp_event_handler_instance_register(WIFI_EVENT, WIFI_EVENT_AP_STADISCONNECTED, &Manager::event_trampoline_, this,
                                        &this->ap_disc_evt_inst_);
    esp_event_handler_instance_register(WIFI_EVENT, WIFI_EVENT_AP_PROBEREQRECVED, &Manager::event_trampoline_, this,
                                        &this->ap_probe_evt_inst_);
#if ESP_IDF_VERSION >= ESP_IDF_VERSION_VAL(6, 0, 0)
    esp_event_handler_instance_register(IP_EVENT, IP_EVENT_ASSIGNED_IP_TO_CLIENT, &Manager::event_trampoline_, this,
                                        &this->ap_ip_evt_inst_);
#else
    esp_event_handler_instance_register(IP_EVENT, IP_EVENT_AP_STAIPASSIGNED, &Manager::event_trampoline_, this,
                                        &this->ap_ip_evt_inst_);
#endif
    {
      // Maximize phone SoftAP compatibility: disable power-save, cap TX to 15 dBm
      // (avoids USB rail dips and close-range RX overload), use plain 802.11b/g
      // (avoids ESP32 HT/AMPDU interop quirks), and plain WPA2-PSK (PMF off).
      esp_err_t ps_err = esp_wifi_set_ps(WIFI_PS_NONE);
      esp_err_t tx_err = esp_wifi_set_max_tx_power(60);  // 60 * 0.25 dBm = 15 dBm
      wifi_mode_t wmode = WIFI_MODE_NULL;
      esp_wifi_get_mode(&wmode);
      esp_err_t bw_err = ESP_OK;
      esp_err_t proto_err = ESP_OK;
      esp_err_t cfg_err = ESP_OK;
      if (wmode == WIFI_MODE_AP || wmode == WIFI_MODE_APSTA) {
        bw_err = esp_wifi_set_bandwidth(WIFI_IF_AP, WIFI_BW_HT20);
        proto_err = esp_wifi_set_protocol(WIFI_IF_AP, WIFI_PROTOCOL_11B | WIFI_PROTOCOL_11G);
        wifi_config_t ap_cfg{};
        if (esp_wifi_get_config(WIFI_IF_AP, &ap_cfg) == ESP_OK && ap_cfg.ap.authmode != WIFI_AUTH_OPEN) {
          ap_cfg.ap.pmf_cfg.capable = false;
          ap_cfg.ap.pmf_cfg.required = false;
          cfg_err = esp_wifi_set_config(WIFI_IF_AP, &ap_cfg);
        }
      }
      int8_t tx_pwr = 0;
      esp_wifi_get_max_tx_power(&tx_pwr);
      wifi_bandwidth_t bw = WIFI_BW_HT20;
      esp_wifi_get_bandwidth(WIFI_IF_AP, &bw);
      uint8_t proto = 0;
      esp_wifi_get_protocol(WIFI_IF_AP, &proto);
      wifi_country_t ctry{};
      esp_wifi_get_country(&ctry);
      wifi_config_t ap_cfg{};
      esp_wifi_get_config(WIFI_IF_AP, &ap_cfg);
      ESP_LOGI(TAG,
               "Wi-Fi radio: mode=%d ap_ch=%u ap_auth=%d cipher=%d bw=%d(err=%d) proto=0x%x(err=%d) "
               "pmf=%d/%d(err=%d) tx=%d(err=%d) ps_err=%d bcn=%u dtim=%u max=%u hid=%u ctry=%.2s(%u+%u)",
               static_cast<int>(wmode), static_cast<unsigned>(ap_cfg.ap.channel),
               static_cast<int>(ap_cfg.ap.authmode), static_cast<int>(ap_cfg.ap.pairwise_cipher),
               static_cast<int>(bw), static_cast<int>(bw_err), static_cast<unsigned>(proto),
               static_cast<int>(proto_err), static_cast<int>(ap_cfg.ap.pmf_cfg.capable),
               static_cast<int>(ap_cfg.ap.pmf_cfg.required), static_cast<int>(cfg_err), static_cast<int>(tx_pwr),
               static_cast<int>(tx_err), static_cast<int>(ps_err), static_cast<unsigned>(ap_cfg.ap.beacon_interval),
               static_cast<unsigned>(ap_cfg.ap.dtim_period), static_cast<unsigned>(ap_cfg.ap.max_connection),
               static_cast<unsigned>(ap_cfg.ap.ssid_hidden), ctry.cc, static_cast<unsigned>(ctry.schan),
               static_cast<unsigned>(ctry.nchan));
    }

    if (esphome::web_server_base::global_web_server_base == nullptr) {
      ESP_LOGE(TAG, "web_server_base missing; Wi-Fi management endpoints not registered");
    }
  }

  void tick() {
    const uint32_t now = esphome::millis();
    this->handle_scan_completion_(now);
    this->step_provisioning_(now);
  }

  bool start_scan(std::string &err_code) {
    if (esphome::wifi::global_wifi_component == nullptr) {
      err_code = "unavailable";
      return false;
    }
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      if (this->phase_ != Phase::IDLE) {
        err_code = "busy";
        return false;
      }
      if (this->scanning_) {
        err_code = "scan_busy";
        return true;  // already scanning; let caller poll
      }
    }

    wifi_scan_config_t cfg{};
    cfg.ssid = nullptr;
    cfg.bssid = nullptr;
    cfg.channel = 0;
    cfg.show_hidden = true;
    cfg.scan_type = WIFI_SCAN_TYPE_ACTIVE;
    cfg.scan_time.active.min = 80;
    cfg.scan_time.active.max = 160;
#ifdef CONFIG_SOC_WIFI_SUPPORTED
    if (esphome::wifi::global_wifi_component->is_connected()) {
      cfg.coex_background_scan = true;
    }
#endif

    this->scan_done_flag_.store(false);
    const esp_err_t err = esp_wifi_scan_start(&cfg, false);
    if (err == ESP_ERR_WIFI_STATE) {
      // A scan is already running in ESPHome's WiFiComponent; attach to its completion.
      std::lock_guard<std::mutex> lock(this->mu_);
      this->scanning_ = true;
      this->scan_started_ms_ = esphome::millis();
      this->scan_error_.clear();
      err_code = "scan_busy";
      return true;
    }
    if (err != ESP_OK) {
      std::lock_guard<std::mutex> lock(this->mu_);
      this->scanning_ = false;
      this->scan_error_ = "scan_failed";
      err_code = "scan_failed";
      ESP_LOGW(TAG, "esp_wifi_scan_start failed: %s", esp_err_to_name(err));
      return false;
    }

    {
      std::lock_guard<std::mutex> lock(this->mu_);
      this->scanning_ = true;
      this->scan_started_ms_ = esphome::millis();
      this->scan_error_.clear();
    }
    return true;
  }

  bool queue_connect(const std::string &ssid, const std::string &password, bool hidden, std::string &err_code) {
    if (esphome::wifi::global_wifi_component == nullptr) {
      err_code = "unavailable";
      return false;
    }
    if (ssid.empty() || ssid.size() > 32 || has_control_chars(ssid)) {
      err_code = "invalid_ssid";
      return false;
    }
    if (has_control_chars(password) || password.size() > 64 || (password.size() > 0 && password.size() < 8)) {
      err_code = "invalid_password_length";
      return false;
    }

    std::lock_guard<std::mutex> lock(this->mu_);
    if (this->phase_ != Phase::IDLE) {
      err_code = "busy";
      return false;
    }

    wipe_bytes(&this->candidate_, sizeof(this->candidate_));
    memcpy(this->candidate_.ssid, ssid.data(), ssid.size());
    if (!password.empty()) {
      memcpy(this->candidate_.password, password.data(), password.size());
    }
    this->candidate_.hidden = hidden;

    this->target_ssid_ = ssid;
    this->error_.clear();
    this->last_result_.clear();
    this->cancel_requested_.store(false);
    this->pending_since_ms_ = esphome::millis();
    this->phase_ = Phase::CONNECT_PENDING;
    return true;
  }

  bool request_cancel(std::string &err_code) {
    std::lock_guard<std::mutex> lock(this->mu_);
    if (this->phase_ == Phase::CONNECT_PENDING) {
      wipe_bytes(&this->candidate_, sizeof(this->candidate_));
      this->target_ssid_.clear();
      this->phase_ = Phase::IDLE;
      this->error_ = "cancelled";
      this->last_result_ = "failed";
      return true;
    }
    if (this->phase_ == Phase::CONNECT_TRYING) {
      this->cancel_requested_.store(true);
      return true;
    }
    err_code = "idle";
    return false;
  }

  std::string build_status_json() {
    auto *wifi = esphome::wifi::global_wifi_component;
    const bool connected = wifi != nullptr && wifi->is_connected();
    char ssid_buf[esphome::wifi::SSID_BUFFER_SIZE];
    const char *cur_ssid = (wifi != nullptr && connected) ? wifi->wifi_ssid_to(ssid_buf) : "";
    const int8_t rssi = (wifi != nullptr && connected) ? wifi->wifi_rssi() : esphome::wifi::WIFI_RSSI_DISCONNECTED;
    const std::string ip = connected ? first_ipv4_string() : "";
    const bool ap_active = wifi != nullptr && wifi->is_ap_active();
    std::string ap_ssid;
    if (wifi != nullptr && wifi->has_ap()) {
      ap_ssid = wifi->get_ap().get_ssid().str();
    }
    const std::string mdns = esphome::App.get_name() + ".local";

    std::string out;
    out.reserve(384);
    Phase ph;
    bool scanning;
    size_t scan_count;
    bool has_saved;
    std::string saved_ssid;
    std::string target;
    std::string err;
    std::string last_res;
    uint32_t elapsed_ms = 0;
    const uint32_t now = esphome::millis();
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      ph = this->phase_;
      scanning = this->scanning_;
      scan_count = this->scan_entries_.size();
      has_saved = this->has_saved_;
      saved_ssid = this->saved_ssid_;
      target = this->target_ssid_;
      err = this->error_;
      last_res = this->last_result_;
      if (ph == Phase::CONNECT_PENDING) {
        elapsed_ms = now - this->pending_since_ms_;
      } else if (ph == Phase::CONNECT_TRYING) {
        elapsed_ms = now - this->connect_started_ms_;
      } else if (ph == Phase::RESTORING) {
        elapsed_ms = now - this->restore_started_ms_;
      }
    }

    const char *state_str = "idle";
    if (ph == Phase::CONNECT_PENDING || ph == Phase::CONNECT_TRYING) {
      state_str = "connecting";
    } else if (ph == Phase::RESTORING) {
      state_str = "restoring";
    } else if (last_res == "connected") {
      state_str = "connected";
    } else if (last_res == "failed") {
      state_str = "failed";
    } else if (scanning) {
      state_str = "scanning";
    }

    const char *cred_src = has_saved ? "saved" : ((wifi != nullptr && wifi->has_sta()) ? "default" : "none");

    out.append("{\"connected\":");
    out.append(connected ? "true" : "false");
    out.append(",\"ssid\":\"");
    append_json_escaped(out, cur_ssid, strlen(cur_ssid));
    out.append("\",\"rssi\":");
    if (connected && rssi != esphome::wifi::WIFI_RSSI_DISCONNECTED) {
      char rbuf[16];
      snprintf(rbuf, sizeof(rbuf), "%d", static_cast<int>(rssi));
      out.append(rbuf);
    } else {
      out.append("null");
    }
    out.append(",\"ip\":\"");
    append_json_escaped(out, ip);
    out.append("\",\"mdns\":\"");
    append_json_escaped(out, mdns);
    out.append("\",\"ap_active\":");
    out.append(ap_active ? "true" : "false");
    out.append(",\"ap_ssid\":\"");
    append_json_escaped(out, ap_ssid);
    out.append("\",\"cred_source\":\"");
    out.append(cred_src);
    out.append("\",\"saved_ssid\":\"");
    append_json_escaped(out, saved_ssid);
    out.append("\",\"has_saved\":");
    out.append(has_saved ? "true" : "false");
    out.append(",\"state\":\"");
    out.append(state_str);
    out.append("\",\"scanning\":");
    out.append(scanning ? "true" : "false");
    out.append(",\"scan_count\":");
    char nbuf[16];
    snprintf(nbuf, sizeof(nbuf), "%u", static_cast<unsigned>(scan_count));
    out.append(nbuf);
    out.append(",\"target_ssid\":\"");
    append_json_escaped(out, target);
    out.append("\",\"error\":\"");
    append_json_escaped(out, err);
    out.append("\",\"last_result\":\"");
    append_json_escaped(out, last_res);
    out.append("\",\"elapsed_ms\":");
    snprintf(nbuf, sizeof(nbuf), "%lu", static_cast<unsigned long>(elapsed_ms));
    out.append(nbuf);
    out.push_back('}');
    return out;
  }

  std::string build_scan_json() {
    std::lock_guard<std::mutex> lock(this->mu_);
    std::string out;
    out.reserve(128 + this->scan_entries_.size() * 64);
    out.append("{\"scanning\":");
    out.append(this->scanning_ ? "true" : "false");
    out.append(",\"error\":\"");
    append_json_escaped(out, this->scan_error_);
    out.append("\",\"hidden_count\":");
    char nbuf[16];
    snprintf(nbuf, sizeof(nbuf), "%u", static_cast<unsigned>(this->hidden_count_));
    out.append(nbuf);
    out.append(",\"networks\":[");
    for (size_t i = 0; i < this->scan_entries_.size(); i++) {
      if (i > 0) out.push_back(',');
      const auto &e = this->scan_entries_[i];
      out.append("{\"ssid\":\"");
      append_json_escaped(out, e.ssid);
      out.append("\",\"rssi\":");
      snprintf(nbuf, sizeof(nbuf), "%d", static_cast<int>(e.rssi));
      out.append(nbuf);
      out.append(",\"lock\":");
      out.append(e.lock ? "true" : "false");
      out.append(",\"channel\":");
      snprintf(nbuf, sizeof(nbuf), "%u", static_cast<unsigned>(e.channel));
      out.append(nbuf);
      out.push_back('}');
    }
    out.append("]}");
    return out;
  }

 private:
  // Captive-portal-only handler: DORMANT (returns false) whenever captive portal is inactive.
  // When the fallback AP portal IS active, it serves Ryvo's onboarding page, exposes /setup/*
  // backed by this same Manager, replaces /config.json with escaped scan JSON, and intercepts
  // /wifisave (GET & POST) so stock CaptivePortal::handle_wifisave() can never overwrite NVS.
  class SetupHandler : public esphome::web_server_idf::AsyncWebHandler {
   public:
    explicit SetupHandler(Manager *mgr) : mgr_(mgr) {}

    bool canHandle(esphome::web_server_idf::AsyncWebServerRequest *request) const override {
#ifdef USE_CAPTIVE_PORTAL
      if (esphome::captive_portal::global_captive_portal == nullptr ||
          !esphome::captive_portal::global_captive_portal->is_active()) {
        return false;
      }
      char url_buf[esphome::web_server_idf::AsyncWebServerRequest::URL_BUF_SIZE];
      auto url = request->url_to(url_buf);
      const auto method = request->method();
      // Keep authenticated dashboard management routes strictly behind AuthMiddlewareHandler.
      if (url.size() >= 11 && memcmp(url.c_str(), "/ryvo/wifi/", 11) == 0) {
        return false;
      }
      if (url == "/wifisave" && (method == HTTP_GET || method == HTTP_POST)) {
        return true;
      }
      if (url == "/setup/status" && method == HTTP_GET) return true;
      if (url == "/setup/scan" && (method == HTTP_GET || method == HTTP_POST)) return true;
      if (url == "/setup/connect" && method == HTTP_POST) return true;
      if (url == "/setup/cancel" && method == HTTP_POST) return true;
      // Handle all other GET requests (including /, /config.json, and OS captive probes).
      return method == HTTP_GET;
#else
      (void) request;
      return false;
#endif
    }

    void handleRequest(esphome::web_server_idf::AsyncWebServerRequest *request) override {
      char url_buf[esphome::web_server_idf::AsyncWebServerRequest::URL_BUF_SIZE];
      auto url = request->url_to(url_buf);
      const auto method = request->method();

      if (url == "/setup/status" && method == HTTP_GET) {
        this->send_json_(request, 200, this->mgr_->build_status_json());
        return;
      }
      if (url == "/config.json" && method == HTTP_GET) {
        this->send_json_(request, 200, this->mgr_->build_scan_json());
        return;
      }
      if (url == "/setup/scan" && method == HTTP_GET) {
        this->send_json_(request, 200, this->mgr_->build_scan_json());
        return;
      }
      if (url == "/setup/scan" && method == HTTP_POST) {
        std::string err;
        const bool ok = this->mgr_->start_scan(err);
        if (ok) {
          this->send_json_(request, 202,
                           err == "scan_busy" ? "{\"ok\":true,\"scanning\":true,\"already\":true}"
                                              : "{\"ok\":true,\"scanning\":true}");
        } else {
          std::string body = "{\"ok\":false,\"error\":\"";
          append_json_escaped(body, err);
          body.append("\"}");
          this->send_json_(request, err == "busy" ? 409 : 500, body);
        }
        return;
      }
      if (url == "/setup/cancel" && method == HTTP_POST) {
        std::string err;
        const bool ok = this->mgr_->request_cancel(err);
        this->send_json_(request, ok ? 200 : 409, ok ? "{\"ok\":true}" : "{\"ok\":false,\"error\":\"idle\"}");
        return;
      }
      // Intercept both /setup/connect and stock /wifisave through the exact same transactional path.
      if ((url == "/setup/connect" && method == HTTP_POST) ||
          (url == "/wifisave" && (method == HTTP_GET || method == HTTP_POST))) {
        std::string ssid = request->arg("ssid");
        std::string password = request->hasArg("password") ? request->arg("password") : request->arg("psk");
        std::string hidden_arg = request->arg("hidden");
        const bool hidden = hidden_arg == "1" || hidden_arg == "true";

        std::string err;
        const bool ok = this->mgr_->queue_connect(ssid, password, hidden, err);
        if (!password.empty()) {
          wipe_bytes(password.data(), password.size());
          password.clear();
        }
        if (ok) {
          std::string body = "{\"ok\":true,\"state\":\"connecting\",\"target_ssid\":\"";
          append_json_escaped(body, ssid);
          body.append("\"}");
          this->send_json_(request, 202, body);
        } else {
          std::string body = "{\"ok\":false,\"error\":\"";
          append_json_escaped(body, err);
          body.append("\"}");
          this->send_json_(request, err == "busy" ? 409 : (err == "unavailable" ? 503 : 400), body);
        }
        return;
      }

      // Serve Ryvo's mobile-first first-time onboarding HTML.
      auto *resp = request->beginResponse(200, "text/html", reinterpret_cast<const uint8_t *>(SETUP_HTML),
                                          sizeof(SETUP_HTML) - 1);
      resp->addHeader("Cache-Control", "no-store");
      request->send(resp);
    }

   private:
    void send_json_(esphome::web_server_idf::AsyncWebServerRequest *request, int code, const std::string &body) {
      send_json_response(request, code, body);
    }

    Manager *mgr_;
  };

  class HttpHandler : public esphome::web_server_idf::AsyncWebHandler {
   public:
    explicit HttpHandler(Manager *mgr) : mgr_(mgr) {}

    bool canHandle(esphome::web_server_idf::AsyncWebServerRequest *request) const override {
      char url_buf[esphome::web_server_idf::AsyncWebServerRequest::URL_BUF_SIZE];
      auto url = request->url_to(url_buf);
      const auto method = request->method();
      if (method == HTTP_GET) {
        return url == "/ryvo/wifi/status" || url == "/ryvo/wifi/scan";
      }
      if (method == HTTP_POST) {
        return url == "/ryvo/wifi/scan" || url == "/ryvo/wifi/connect" || url == "/ryvo/wifi/cancel";
      }
      return false;
    }

    void handleRequest(esphome::web_server_idf::AsyncWebServerRequest *request) override {
      char url_buf[esphome::web_server_idf::AsyncWebServerRequest::URL_BUF_SIZE];
      auto url = request->url_to(url_buf);
      const auto method = request->method();

      if (method == HTTP_GET && url == "/ryvo/wifi/status") {
        this->send_json_(request, 200, this->mgr_->build_status_json());
        return;
      }
      if (url == "/ryvo/wifi/scan" && method == HTTP_GET) {
        this->send_json_(request, 200, this->mgr_->build_scan_json());
        return;
      }
      if (url == "/ryvo/wifi/scan" && method == HTTP_POST) {
        std::string err;
        const bool ok = this->mgr_->start_scan(err);
        if (ok) {
          std::string body = err == "scan_busy" ? "{\"ok\":true,\"scanning\":true,\"already\":true}"
                                                : "{\"ok\":true,\"scanning\":true}";
          this->send_json_(request, 202, body);
        } else {
          int code = err == "busy" ? 409 : 500;
          std::string body = "{\"ok\":false,\"error\":\"";
          append_json_escaped(body, err);
          body.append("\"}");
          this->send_json_(request, code, body);
        }
        return;
      }
      if (url == "/ryvo/wifi/connect" && method == HTTP_POST) {
        std::string ssid = request->arg("ssid");
        std::string password = request->arg("password");
        std::string hidden_arg = request->arg("hidden");
        const bool hidden = hidden_arg == "1" || hidden_arg == "true";

        std::string err;
        const bool ok = this->mgr_->queue_connect(ssid, password, hidden, err);
        if (!password.empty()) {
          wipe_bytes(password.data(), password.size());
          password.clear();
        }
        if (ok) {
          std::string body = "{\"ok\":true,\"state\":\"connecting\",\"target_ssid\":\"";
          append_json_escaped(body, ssid);
          body.append("\"}");
          this->send_json_(request, 202, body);
        } else {
          int code = err == "busy" ? 409 : (err == "unavailable" ? 503 : 400);
          std::string body = "{\"ok\":false,\"error\":\"";
          append_json_escaped(body, err);
          body.append("\"}");
          this->send_json_(request, code, body);
        }
        return;
      }
      if (url == "/ryvo/wifi/cancel" && method == HTTP_POST) {
        std::string err;
        const bool ok = this->mgr_->request_cancel(err);
        if (ok) {
          this->send_json_(request, 200, "{\"ok\":true}");
        } else {
          this->send_json_(request, 409, "{\"ok\":false,\"error\":\"idle\"}");
        }
        return;
      }
      this->send_json_(request, 404, "{\"ok\":false,\"error\":\"not_found\"}");
    }

   private:
    void send_json_(esphome::web_server_idf::AsyncWebServerRequest *request, int code, const std::string &body) {
      send_json_response(request, code, body);
    }

    Manager *mgr_;
  };

  static void event_trampoline_(void *arg, esp_event_base_t base, int32_t event_id, void *event_data) {
    auto *self = static_cast<Manager *>(arg);
    if (base == WIFI_EVENT && event_id == WIFI_EVENT_SCAN_DONE) {
      self->scan_done_at_ms_.store(esphome::millis());
      self->scan_done_flag_.store(true);
    } else if (base == WIFI_EVENT && event_id == WIFI_EVENT_AP_STACONNECTED && event_data != nullptr) {
      auto *it = static_cast<wifi_event_ap_staconnected_t *>(event_data);
      ESP_LOGI(TAG, "AP client connected MAC=%02X:%02X:%02X:%02X:%02X:%02X aid=%u", it->mac[0], it->mac[1], it->mac[2],
               it->mac[3], it->mac[4], it->mac[5], static_cast<unsigned>(it->aid));
    } else if (base == WIFI_EVENT && event_id == WIFI_EVENT_AP_STADISCONNECTED && event_data != nullptr) {
      auto *it = static_cast<wifi_event_ap_stadisconnected_t *>(event_data);
      ESP_LOGW(TAG, "AP client disconnected MAC=%02X:%02X:%02X:%02X:%02X:%02X reason=%u", it->mac[0], it->mac[1],
               it->mac[2], it->mac[3], it->mac[4], it->mac[5], static_cast<unsigned>(it->reason));
    } else if (base == WIFI_EVENT && event_id == WIFI_EVENT_AP_PROBEREQRECVED && event_data != nullptr) {
      auto *it = static_cast<wifi_event_ap_probe_req_rx_t *>(event_data);
      const uint32_t now = esphome::millis();
      int slot = 0;
      bool found = false;
      uint32_t oldest_ms = UINT32_MAX;
      for (int i = 0; i < 6; i++) {
        if (self->probe_seen_[i].used && memcmp(self->probe_seen_[i].mac, it->mac, 6) == 0) {
          slot = i;
          found = true;
          break;
        }
        if (!self->probe_seen_[i].used) {
          slot = i;
          oldest_ms = 0;
          break;
        }
        if (self->probe_seen_[i].last_ms < oldest_ms) {
          oldest_ms = self->probe_seen_[i].last_ms;
          slot = i;
        }
      }
      if (!found || (now - self->probe_seen_[slot].last_ms) >= 3000) {
        self->probe_seen_[slot].used = true;
        memcpy(self->probe_seen_[slot].mac, it->mac, 6);
        self->probe_seen_[slot].last_ms = now;
        ESP_LOGI(TAG, "AP probe MAC=%02X:%02X:%02X:%02X:%02X:%02X rssi=%d", it->mac[0], it->mac[1], it->mac[2],
                 it->mac[3], it->mac[4], it->mac[5], it->rssi);
      }
#if ESP_IDF_VERSION >= ESP_IDF_VERSION_VAL(6, 0, 0)
    } else if (base == IP_EVENT && event_id == IP_EVENT_ASSIGNED_IP_TO_CLIENT && event_data != nullptr) {
      auto *it = static_cast<ip_event_assigned_ip_to_client_t *>(event_data);
      ESP_LOGI(TAG, "AP assigned IP " IPSTR, IP2STR(&it->ip));
#else
    } else if (base == IP_EVENT && event_id == IP_EVENT_AP_STAIPASSIGNED && event_data != nullptr) {
      auto *it = static_cast<ip_event_ap_staipassigned_t *>(event_data);
      ESP_LOGI(TAG, "AP assigned IP " IPSTR, IP2STR(&it->ip));
#endif
    } else if (base == WIFI_EVENT && event_id == WIFI_EVENT_STA_DISCONNECTED && event_data != nullptr) {
      auto *it = static_cast<wifi_event_sta_disconnected_t *>(event_data);
      // Capture disconnect events for the active candidate SSID only.
      if (self->watching_target_.load()) {
        const size_t tlen = self->watch_ssid_len_.load();
        if (tlen > 0 && it->ssid_len == tlen && memcmp(it->ssid, self->watch_ssid_, tlen) == 0) {
          if (it->reason == WIFI_REASON_NO_AP_FOUND) {
            self->disc_not_found_count_.fetch_add(1);
          } else if (is_auth_disconnect_reason(it->reason)) {
            self->disc_auth_fail_count_.fetch_add(1);
          } else if (it->reason != WIFI_REASON_ASSOC_LEAVE) {
            self->disc_other_count_.fetch_add(1);
          }
          self->last_disc_reason_.store(it->reason);
        }
      }
    }
  }

  void restore_saved_on_boot_() {
    SavedWifiRecord rec{};
    if (!this->pref_.load(&rec)) return;
    if (rec.magic != PREF_MAGIC || rec.version != PREF_VERSION) return;
    rec.ssid[sizeof(rec.ssid) - 1] = '\0';
    rec.password[sizeof(rec.password) - 1] = '\0';
    const uint32_t expect = calc_crc32(reinterpret_cast<const uint8_t *>(&rec), offsetof(SavedWifiRecord, crc32));
    if (expect != rec.crc32 || rec.ssid[0] == '\0') {
      ESP_LOGW(TAG, "Ignoring invalid saved Wi-Fi record");
      wipe_bytes(&rec, sizeof(rec));
      return;
    }

    const bool hidden = (rec.flags & FLAG_HIDDEN) != 0;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      this->has_saved_ = true;
      this->saved_ssid_ = rec.ssid;
    }

    auto *wifi = esphome::wifi::global_wifi_component;
    const auto cur = wifi->get_sta();
    if (cur.get_ssid() != rec.ssid || cur.get_hidden() != hidden) {
      esphome::wifi::WiFiAP ap{};
      ap.set_ssid(rec.ssid);
      ap.set_password(rec.password);
      ap.set_hidden(hidden);
      wifi->set_sta(ap);
      if (!hidden) {
        // Keep ESPHome's own config-hash pref aligned so future fast boots match immediately.
        wifi->save_wifi_sta(rec.ssid, rec.password);
      }
      wifi->start_connecting(ap);
      ESP_LOGI(TAG, "Applied saved Wi-Fi credentials for SSID '%s'", rec.ssid);
    }
    wipe_bytes(&rec, sizeof(rec));
  }

  bool persist_verified_(const Candidate &cand) {
    SavedWifiRecord rec{};
    rec.magic = PREF_MAGIC;
    rec.version = PREF_VERSION;
    rec.flags = cand.hidden ? FLAG_HIDDEN : 0;
    strncpy(rec.ssid, cand.ssid, sizeof(rec.ssid) - 1);
    strncpy(rec.password, cand.password, sizeof(rec.password) - 1);
    rec.crc32 = calc_crc32(reinterpret_cast<const uint8_t *>(&rec), offsetof(SavedWifiRecord, crc32));

    const bool saved = this->pref_.save(&rec);
    esphome::global_preferences->sync();
    wipe_bytes(&rec, sizeof(rec));
    if (!saved) {
      ESP_LOGE(TAG, "Failed to persist verified Wi-Fi record");
      return false;
    }

    auto *wifi = esphome::wifi::global_wifi_component;
    if (wifi != nullptr) {
      wifi->save_wifi_sta(cand.ssid, cand.password);
      if (cand.hidden) {
        esphome::wifi::WiFiAP ap{};
        ap.set_ssid(cand.ssid);
        ap.set_password(cand.password);
        ap.set_hidden(true);
        wifi->set_sta(ap);
      }
    }

    std::lock_guard<std::mutex> lock(this->mu_);
    this->has_saved_ = true;
    this->saved_ssid_ = cand.ssid;
    if (this->on_commit_cb_ != nullptr) this->on_commit_cb_();
    return true;
  }

  void handle_scan_completion_(uint32_t now) {
    bool is_scanning;
    uint32_t started;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      is_scanning = this->scanning_;
      started = this->scan_started_ms_;
    }
    if (!is_scanning) return;

    if (this->scan_done_flag_.load()) {
      const uint32_t done_at = this->scan_done_at_ms_.load();
      if (now - done_at < SCAN_READ_DELAY_MS) return;
      this->scan_done_flag_.store(false);

      std::vector<ScanEntry> dedup;
      size_t hidden = 0;
      auto *wifi = esphome::wifi::global_wifi_component;
      if (wifi != nullptr) {
        for (const auto &res : wifi->get_scan_result()) {
          if (res.get_is_hidden() || res.get_ssid().empty()) {
            hidden++;
            continue;
          }
          std::string ssid = res.get_ssid().str();
          bool found = false;
          for (auto &e : dedup) {
            if (e.ssid == ssid) {
              if (res.get_rssi() > e.rssi) {
                e.rssi = res.get_rssi();
                e.lock = res.get_with_auth();
                e.channel = res.get_channel();
              }
              found = true;
              break;
            }
          }
          if (!found) {
            dedup.push_back({std::move(ssid), res.get_rssi(), res.get_with_auth(), res.get_channel()});
          }
        }
      }

      std::sort(dedup.begin(), dedup.end(), [](const ScanEntry &a, const ScanEntry &b) {
        if (a.rssi != b.rssi) return a.rssi > b.rssi;
        return a.ssid < b.ssid;
      });
      if (dedup.size() > MAX_SCAN_RESULTS) {
        dedup.resize(MAX_SCAN_RESULTS);
      }

      std::lock_guard<std::mutex> lock(this->mu_);
      this->scan_entries_ = std::move(dedup);
      this->hidden_count_ = hidden;
      this->scanning_ = false;
      this->scan_error_.clear();
      return;
    }

    if (now - started > SCAN_TIMEOUT_MS) {
      std::lock_guard<std::mutex> lock(this->mu_);
      this->scanning_ = false;
      this->scan_error_ = "scan_timeout";
    }
  }

  void begin_restore_(const char *reason, uint32_t now) {
    this->watching_target_.store(false);
    this->watch_ssid_len_.store(0);
    wipe_bytes(this->watch_ssid_, sizeof(this->watch_ssid_));

    auto *wifi = esphome::wifi::global_wifi_component;
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      wipe_bytes(&this->candidate_, sizeof(this->candidate_));
      this->error_ = reason;
      this->last_result_ = "failed";
    }
    if (this->on_clear_cb_ != nullptr) this->on_clear_cb_();

    ESP_LOGW(TAG, "Wi-Fi change failed (%s); restoring previous network", reason);
    if (wifi != nullptr && !this->prev_sta_.get_ssid().empty()) {
      wifi->set_sta(this->prev_sta_);
      wifi->start_connecting(this->prev_sta_);
      std::lock_guard<std::mutex> lock(this->mu_);
      this->restore_started_ms_ = now;
      this->phase_ = Phase::RESTORING;
    } else {
      // Fresh device with no prior working network: stop retrying the failed candidate
      // so the fallback setup AP stays quiet and ready for another attempt.
      if (wifi != nullptr) {
        wifi->clear_sta();
        esp_wifi_disconnect();
      }
      std::lock_guard<std::mutex> lock(this->mu_);
      this->phase_ = Phase::IDLE;
    }
  }

  void step_provisioning_(uint32_t now) {
    auto *wifi = esphome::wifi::global_wifi_component;
    if (wifi == nullptr) return;

    Phase ph;
    uint32_t pending_ms = 0;
    uint32_t connect_ms = 0;
    uint32_t restore_ms = 0;
    Candidate cand_copy{};
    {
      std::lock_guard<std::mutex> lock(this->mu_);
      ph = this->phase_;
      pending_ms = this->pending_since_ms_;
      connect_ms = this->connect_started_ms_;
      restore_ms = this->restore_started_ms_;
      if (ph == Phase::CONNECT_PENDING || ph == Phase::CONNECT_TRYING) {
        cand_copy = this->candidate_;
      }
    }

    if (ph == Phase::CONNECT_PENDING) {
      if (now - pending_ms < CONNECT_DELAY_MS) return;

      // Snapshot previously working credentials in RAM before touching Wi-Fi.
      this->prev_sta_ = wifi->get_sta();

      // Prepare lock-free disconnect watcher for the candidate SSID.
      this->watching_target_.store(false);
      wipe_bytes(this->watch_ssid_, sizeof(this->watch_ssid_));
      const size_t slen = strlen(cand_copy.ssid);
      memcpy(this->watch_ssid_, cand_copy.ssid, slen);
      this->watch_ssid_len_.store(slen);
      this->disc_auth_fail_count_.store(0);
      this->disc_not_found_count_.store(0);
      this->disc_other_count_.store(0);
      this->last_disc_reason_.store(0);
      this->cancel_requested_.store(false);
      this->watching_target_.store(true);

      esphome::wifi::WiFiAP ap{};
      ap.set_ssid(cand_copy.ssid);
      ap.set_password(cand_copy.password);
      // Use hidden=true during verification so ESPHome's retry phase stays on the
      // requested SSID (EXPLICIT_HIDDEN) instead of falling through to scan_result_[0]
      // (a neighboring AP) when keep_scan_results(true) is enabled. The user's real
      // cand_copy.hidden value is persisted on verified success in persist_verified_().
      ap.set_hidden(true);
      wipe_bytes(&cand_copy, sizeof(cand_copy));

      ESP_LOGI(TAG, "Attempting Wi-Fi connection to SSID '%s' (RAM only until verified)", ap.get_ssid().c_str());
      wifi->set_sta(ap);
      wifi->start_connecting(ap);

      std::lock_guard<std::mutex> lock(this->mu_);
      this->connect_started_ms_ = esphome::millis();
      this->phase_ = Phase::CONNECT_TRYING;
      return;
    }

    if (ph == Phase::CONNECT_TRYING) {
      if (this->cancel_requested_.load()) {
        this->cancel_requested_.store(false);
        wipe_bytes(&cand_copy, sizeof(cand_copy));
        this->begin_restore_("cancelled", now);
        return;
      }

      const uint32_t elapsed = now - connect_ms;
      if (elapsed >= 600 && wifi->is_connected()) {
        char cur_buf[esphome::wifi::SSID_BUFFER_SIZE];
        const char *cur_ssid = wifi->wifi_ssid_to(cur_buf);
        const std::string ip = first_ipv4_string();
        if (strcmp(cur_ssid, cand_copy.ssid) == 0 && !ip.empty()) {
          if (!this->persist_verified_(cand_copy)) {
            wipe_bytes(&cand_copy, sizeof(cand_copy));
            this->begin_restore_("storage_error", now);
            return;
          }
          this->watching_target_.store(false);
          wipe_bytes(&cand_copy, sizeof(cand_copy));
          ESP_LOGI(TAG, "Verified Wi-Fi connection to '%s' (%s); credentials persisted", cur_ssid, ip.c_str());
          std::lock_guard<std::mutex> lock(this->mu_);
          wipe_bytes(&this->candidate_, sizeof(this->candidate_));
          this->error_.clear();
          this->last_result_ = "connected";
          this->phase_ = Phase::IDLE;
          return;
        }
      }

      wipe_bytes(&cand_copy, sizeof(cand_copy));
      const uint32_t auth_fails = this->disc_auth_fail_count_.load();
      const uint32_t not_found = this->disc_not_found_count_.load();
      const uint32_t other_fails = this->disc_other_count_.load();

      if (auth_fails >= 2 || (elapsed >= 8000 && auth_fails >= 1)) {
        this->begin_restore_("wrong_password", now);
        return;
      }
      if (not_found >= 2 || (elapsed >= 10000 && not_found >= 1)) {
        this->begin_restore_("network_not_found", now);
        return;
      }
      if (elapsed >= CONNECT_TIMEOUT_MS) {
        const char *reason = auth_fails > 0 ? "wrong_password"
                                            : (not_found > 0 ? "network_not_found"
                                                             : (other_fails > 0 ? "connect_failed" : "timeout"));
        this->begin_restore_(reason, now);
        return;
      }
      return;
    }

    if (ph == Phase::RESTORING) {
      if (wifi->is_connected() || now - restore_ms >= RESTORE_TIMEOUT_MS) {
        std::lock_guard<std::mutex> lock(this->mu_);
        this->phase_ = Phase::IDLE;
      }
      return;
    }
  }

  bool early_registered_{false};
  bool initialized_{false};
  esphome::ESPPreferenceObject pref_{};
  esp_event_handler_instance_t scan_evt_inst_{nullptr};
  esp_event_handler_instance_t disc_evt_inst_{nullptr};
  esp_event_handler_instance_t ap_conn_evt_inst_{nullptr};
  esp_event_handler_instance_t ap_disc_evt_inst_{nullptr};
  esp_event_handler_instance_t ap_probe_evt_inst_{nullptr};
  esp_event_handler_instance_t ap_ip_evt_inst_{nullptr};
  struct ProbeSlot {
    bool used{false};
    uint8_t mac[6]{};
    uint32_t last_ms{0};
  };
  ProbeSlot probe_seen_[6]{};
  void (*on_commit_cb_)(){nullptr};
  void (*on_clear_cb_)(){nullptr};
#ifndef RYVO_PAIRED_ONLY
  SetupHandler setup_handler_{this};
  HttpHandler http_handler_{this};
#endif

  std::mutex mu_;
  Phase phase_{Phase::IDLE};
  Candidate candidate_{};
  esphome::wifi::WiFiAP prev_sta_{};
  bool has_saved_{false};
  std::string saved_ssid_;
  std::string target_ssid_;
  std::string error_;
  std::string last_result_;
  uint32_t pending_since_ms_{0};
  uint32_t connect_started_ms_{0};
  uint32_t restore_started_ms_{0};

  bool scanning_{false};
  uint32_t scan_started_ms_{0};
  std::string scan_error_;
  std::vector<ScanEntry> scan_entries_;
  size_t hidden_count_{0};

  std::atomic<bool> scan_done_flag_{false};
  std::atomic<uint32_t> scan_done_at_ms_{0};

  std::atomic<bool> watching_target_{false};
  std::atomic<size_t> watch_ssid_len_{0};
  char watch_ssid_[33]{};
  std::atomic<uint32_t> disc_auth_fail_count_{0};
  std::atomic<uint32_t> disc_not_found_count_{0};
  std::atomic<uint32_t> disc_other_count_{0};
  std::atomic<uint8_t> last_disc_reason_{0};
  std::atomic<bool> cancel_requested_{false};
};

inline Manager &instance() {
  static Manager mgr;
  return mgr;
}

inline void register_early() { instance().register_early(); }
inline void init() { instance().init(); }
inline void tick() { instance().tick(); }
inline void set_callbacks(void (*on_commit)(), void (*on_clear)()) { instance().set_callbacks(on_commit, on_clear); }
inline void clear_saved_wifi() { instance().clear_saved_wifi(); }
inline bool start_scan(std::string &err) { return instance().start_scan(err); }
inline bool queue_connect(const std::string &ssid, const std::string &password, bool hidden, std::string &err) {
  return instance().queue_connect(ssid, password, hidden, err);
}
inline bool request_cancel(std::string &err) { return instance().request_cancel(err); }
inline std::string build_status_json() { return instance().build_status_json(); }
inline std::string build_scan_json() { return instance().build_scan_json(); }

}  // namespace ryvo_wifi

#else  // non-ESP32 platforms keep shared modules compiling cleanly as no-op
namespace ryvo_wifi {
inline void register_early() {}
inline void init() {}
inline void tick() {}
inline void set_callbacks(void (*)(), void (*)()) {}
inline void clear_saved_wifi() {}
}  // namespace ryvo_wifi
#endif
