# Ryvo modules

Reusable configuration blocks, included by the nodes that need them.

Active combined module:

| File | Contains |
| --- | --- |
| `all.yaml` | `web_server` (port 80, auth, local v3 UI), `i2c`, `bme280_i2c`, motion (`GPIO27`), MQ-2 indicator (`GPIO34`), 8 relays (`relay_1`–`relay_8`), `mcp23017` wall switches, and `auto_mode` |

Planned split (optional future refactor):

| File | Contains | Step |
| --- | --- | --- |
| `i2c_bus.yaml` | `i2c:` on SDA GPIO21 / SCL GPIO22 | 3 (sensors) |
| `bme280.yaml` | `sensor: bme280`, temperature / humidity / pressure | 3 |
| `mcp23017.yaml` | `mcp23017:` + 8 wall-switch binary sensors | 5 (switches) |
| `motion.yaml` | HC-SR501 on GPIO27 | 3 |
| `mq2.yaml` | MQ-2 analog indicator on GPIO34, controls nothing | 3 |
| `relays.yaml` | 8 relays, stable IDs `relay_1` … `relay_8`, off at boot | 4 (relays) |
| `automations.yaml` | wall switch → relay logic, motion rules | 6 |

Nothing here is executed until a node includes it in its `packages:` block.
