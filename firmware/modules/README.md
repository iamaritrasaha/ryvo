# Ryvo modules

Reusable configuration blocks, included by the nodes that need them.

Planned (added in later steps, not present yet):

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
