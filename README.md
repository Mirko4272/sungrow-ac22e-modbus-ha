# Sungrow AC22E wallbox → Home Assistant (local, read-only Modbus TCP)

Read the **Sungrow AC22E-01** wallbox locally in Home Assistant – energy meter, charging power,
state, currents – plus the **charging mode**, which (surprisingly) lives in the inverter, not in the wallbox.
No cloud, no extra hardware, no custom integration: just the built-in HA `modbus` integration.

🇩🇪 [Deutsche Kurzfassung weiter unten](#deutsch)

> **Read-only.** Nothing in this repo writes to the wallbox or the inverter.
> Starting/stopping a charge or changing the current is **not** covered.

## Tested setup

| | |
|---|---|
| Wallbox | Sungrow AC22E-01, firmware `LE-01.1E1.001.901.25`, connected via **WLAN** |
| Inverter | Sungrow SH hybrid (10 kW), wallbox connected to it via RS485 |
| Home Assistant | 2026.12 (HA OS) |
| Inverter integration | [mkaiser Sungrow-SHx-Inverter-Modbus-Home-Assistant](https://github.com/mkaiser/Sungrow-SHx-Inverter-Modbus-Home-Assistant) via the inverter **LAN port** |

If you have a different firmware or setup, please open an issue with your results – that is the most useful thing to collect right now.

## Key findings

1. **The wallbox answers plain Modbus TCP on port 502, unit/slave ID 2**, at its own WLAN IP.
   Official documents mention TLS on port 516 only; on this firmware plain 502 works as well.
2. **The charging mode is stored in the inverter**, holding register **33540** (unit 1, inverter LAN port):

   | Code | Mode in iSolarCloud app |
   |---|---|
   | 160 | Fast charging |
   | 161 | PV surplus charging |
   | 162 | Scheduled charging (amount/time) |
   | 163 | Custom charging |

   Verified by switching modes in the app; the inverter picks up a change after about one minute.
   Register 21321 in the wallbox stays the same when the mode changes – it is a current value (see below), not the mode.
3. **Charging current limit** = inverter holding register **33544** in 0.1 A (160 = 16.0 A → 3 × 230 V × 16 A ≈ 11 kW).
4. The **inverter LAN port accepts only one Modbus connection** – see [One connection only](#one-connection-only-important) below. The wallbox itself accepted a second connection next to HA.
5. The wallbox is reported to close idle connections after ~60 s → poll at least one sensor every ≤ 30 s.

## Registers (HA addresses, 0-based)

### Wallbox – unit 2, port 502

| Register | Function | Meaning | Type | Status |
|---|---|---|---|---|
| 21299 | input | Total charged energy | uint32, low word first, Wh | ✅ matches device |
| 21302 / 21304 / 21306 | input | Current L1 / L2 / L3 | uint16 × 0.1 A | ⏳ 0 while idle |
| 21307 | input | Charging power | uint32, low word first, W | ⏳ 0 while idle |
| 21309 | input | Energy of current/last session | uint32, low word first, Wh | ⏳ |
| 21316 | input | State: 1 idle, 2 standby, 3 charging, 4 paused (charger), 5 paused (vehicle), 6 finished, 8 disabled, 9 fault | uint16 | ✅ 1 = idle |
| 21321 | input | Available charging current | uint16 × 0.1 A | ✅ 161 = 16.1 A |
| 21218–21234 | input | Firmware version (ASCII) | | read |
| 21261 / 21262 / 21263 | input | Nominal 230 V / max 32.0 A / min 6.0 A | | read |
| 21271 / 21272 | input | Min / max power 4140 W / 22080 W | | read |
| 21224–21229 | holding | Wallbox clock (YY MM DD hh mm ss, UTC) | | read |
| 21233–21239 | holding | WLAN SSID (ASCII) | | read |

Register meanings for 21302–21321 follow the register list in the
[mkaiser project](https://github.com/mkaiser/Sungrow-SHx-Inverter-Modbus-Home-Assistant) (branch `proper-ha-integration`, `doc/wallbox_registers.md`).
⏳ = not yet confirmed during a real charging session – reports welcome.

### Inverter – unit 1, LAN port 502

| Register | Function | Meaning |
|---|---|---|
| 33540 | holding | Wallbox charging mode (160–163, see above) |
| 33544 | holding | Wallbox current limit, 0.1 A |

## Files

| File | Purpose |
|---|---|
| [`packages/sungrow_wallbox.yaml`](packages/sungrow_wallbox.yaml) | HA package: Modbus sensors, mode/state as text, monthly/yearly utility meters |
| [`examples/add_to_inverter_hub.yaml`](examples/add_to_inverter_hub.yaml) | The two inverter sensors (mode, current limit) to paste into your existing inverter hub |
| [`tools/wallbox_scan.sh`](tools/wallbox_scan.sh) | Read-only register scanner (bash only, runs in the HA Terminal add-on) |

## Installation

1. Find the wallbox IP in your router (it is the device in WLAN, not the inverter) and give it a fixed IP.
2. Optional: test it from the HA terminal: `bash wallbox_scan.sh <WALLBOX_IP> 2`
   – register 21299 should show your total energy (Wh, low word first).
3. Copy `packages/sungrow_wallbox.yaml` to `/config/packages/` and replace `WALLBOX_IP`.
4. Add the two inverter sensors from [`examples/add_to_inverter_hub.yaml`](examples/add_to_inverter_hub.yaml)
   (charging mode 33540, current limit 33544) to the Modbus hub **you already use for the inverter**
   (mkaiser package: hub `SungrowSHx`). **Do not create a second hub for the inverter.**
5. Make sure packages are enabled in `configuration.yaml`:
   ```yaml
   homeassistant:
     packages: !include_dir_named packages
   ```
6. Developer tools → YAML → Check configuration → Restart.

## How the registers were found

1. Scan idle: `bash wallbox_scan.sh <IP> 2 > idle.txt`
2. Change one thing (charging mode in the app, start a charge) and scan again: `> after.txt`
3. `diff idle.txt after.txt` – whatever changes (besides the clock) is your register.

That is how it turned out that the mode does **not** change anything in the wallbox – and is found in the inverter instead.

## One connection only (important)

The Sungrow inverter **LAN port accepts exactly one Modbus TCP connection**. What happened here:

- Version 1.0 of this package opened a **second hub** to the inverter LAN port for registers 33540/33544.
  Together with the existing mkaiser hub that meant two clients on a one-client port.
- After Home Assistant restarts the LAN port then **refused every new connection**
  (`[Errno 104] Connection reset by peer` / `Connect call failed`) – the TCP connection is accepted
  and immediately reset on the first request.
- This state did **not** clear by waiting (more than 13 hours without any access) or by restarting the router
  (network link down for several minutes). Shutting down/booting via the iSolarCloud app is not expected to help
  either – according to the manual it only stops the power stage, the communication keeps running.
- Temporary workaround: the inverter also answers on its second network interface (in this setup an
  Espressif/WLAN device). It delivers almost everything, but **not** the meter phase voltages/currents
  (registers 5740–5745) and some version strings.

**Recommendations**

1. Only **one** client per inverter LAN port – put 33540/33544 into your existing hub (that is what v1.1 does).
2. Do not run test tools (scanners, `nc`, other integrations) against the inverter LAN port while HA is connected.
3. If several clients need the inverter (HA, evcc, …), put a **Modbus proxy** in between, e.g. the
   [modbus-proxy add-on](https://github.com/Akulatraxas/ha-modbusproxy): the proxy keeps the one connection to the inverter,
   all clients talk to the proxy. ⏳ *Being tested here – results will be added.*
4. To clear a locked LAN port the manual's full disconnect is expected to be needed: stop via app,
   AC breaker off, DC switch off, battery switch off, wait, switch on again. ⏳ *Result will be added.*

## Utility meters and the year change

The package counts monthly/yearly energy with `utility_meter` on the **total** energy sensor
(`sensor.wallbox_energy_total`) with `periodically_resetting: false`.

- ✅ **Year change 2026 → 2027 verified** on this setup: the yearly meter reset to 0 at 00:00,
  the previous year is kept in the attribute `last_period`, the monthly meter reset as well.
- Why `periodically_resetting: false`: with this setting the meter calculates *new value − last stored valid value*
  (`last_valid_state`). After a restart or a short outage of the source nothing is lost – the difference is
  counted on the next change of the source.
- Source sensors with a long `scan_interval` (e.g. 600 s) only change every few minutes – the meter then also
  only updates every few minutes. That is expected.
- ⚠️ **Do not switch the `source` of an existing utility meter** (e.g. from a daily counter to a total counter)
  while `periodically_resetting: false` is set. The meter keeps the `last_valid_state` of the *old* source and
  counts the whole total as consumption on the first change of the new source (seen here: +1349 kWh in one step).
  If you have to switch: calibrate the meter (`utility_meter.calibrate`) **after** the new source has changed once,
  or create a new meter with a new `unique_id`.

## Limitations

- Read-only. Writing (start/stop, current) is not tested and not recommended without official documentation.
- Only one tested device/firmware so far.
- Not affiliated with Sungrow. Use at your own risk.

---

## Deutsch

Liest die **Sungrow AC22E-01** lokal in Home Assistant aus (Zählerstand, Ladeleistung, Status, Phasenströme) – **nur lesen**, ohne Cloud.

Wichtigste Erkenntnisse:
- Die Wallbox antwortet an ihrer **eigenen WLAN-IP auf Port 502, Unit 2** (normales Modbus TCP, kein TLS nötig – getestet mit Firmware LE-01.1E1.001.901.25).
- Der **Lademodus steht im Wechselrichter**, Holding-Register **33540**: 160 Schnellladen, 161 PV-Überschuss, 162 Terminiert, 163 Benutzerdefiniert.
- **Ladestrom-Grenze**: Wechselrichter-Register **33544** in 0,1 A.
- Der LAN-Port des Wechselrichters erlaubt **nur eine** Modbus-Verbindung. Deshalb gehören die beiden
  Wechselrichter-Register **in den vorhandenen Wechselrichter-Hub** (Datei `examples/add_to_inverter_hub.yaml`),
  **kein zweiter Hub**. Ein zweiter Client hat hier den LAN-Port so blockiert, dass er nach HA-Neustarts jede
  Verbindung abgewiesen hat (Errno 104) – auch nach vielen Stunden Ruhe und einem Router-Neustart.
  Für mehrere Clients: Modbus-Proxy dazwischen. Details siehe „One connection only“.

- **Jahreswechsel 2026 → 2027 geprüft:** Monats- und Jahreszähler sind um 00:00 sauber auf 0 gegangen,
  das Vorjahr steht im Attribut `last_period`.
- **Achtung:** Bei einem bestehenden `utility_meter` mit `periodically_resetting: false` nicht einfach die `source`
  wechseln – er rechnet sonst einmal den ganzen Zählerstand als Verbrauch. Details siehe „Utility meters and the year change“.

Installation: siehe oben (Schritt 1–6), Register-Tabelle gilt genauso.
Erfahrungen mit anderen Firmware-Ständen gern als Issue melden.

## Changelog

- **1.1.1 (2027-01-01)** – README only: year change verified; new section "Utility meters and the year change"
  (why `periodically_resetting: false`, warning about switching the source of an existing meter). No code changes.
- **1.1 (2027-01-01)** – inverter registers 33540/33544 moved out of the package into
  `examples/add_to_inverter_hub.yaml` (no second hub anymore); new section "One connection only";
  tested setup corrected (inverter via LAN port).
- **1.0 (2026-12-28)** – first release.

## License

MIT – see [LICENSE](LICENSE).
# Sungrow AC22E wallbox → Home Assistant (local, read-only Modbus TCP)

Read the **Sungrow AC22E-01** wallbox locally in Home Assistant – energy meter, charging power,
state, currents – plus the **charging mode**, which (surprisingly) lives in the inverter, not in the wallbox.
No cloud, no extra hardware, no custom integration: just the built-in HA `modbus` integration.

🇩🇪 [Deutsche Kurzfassung weiter unten](#deutsch)

> **Read-only.** Nothing in this repo writes to the wallbox or the inverter.
> Starting/stopping a charge or changing the current is **not** covered.

## Tested setup

| | |
|---|---|
| Wallbox | Sungrow AC22E-01, firmware `LE-01.1E1.001.901.25`, connected via **WLAN** |
| Inverter | Sungrow SH hybrid (10 kW), wallbox connected to it via RS485 |
| Home Assistant | 2026.12 (HA OS) |
| Inverter integration | [mkaiser Sungrow-SHx-Inverter-Modbus-Home-Assistant](https://github.com/mkaiser/Sungrow-SHx-Inverter-Modbus-Home-Assistant) via the inverter **LAN port** |

If you have a different firmware or setup, please open an issue with your results – that is the most useful thing to collect right now.

## Key findings

1. **The wallbox answers plain Modbus TCP on port 502, unit/slave ID 2**, at its own WLAN IP.
   Official documents mention TLS on port 516 only; on this firmware plain 502 works as well.
2. **The charging mode is stored in the inverter**, holding register **33540** (unit 1, inverter LAN port):

   | Code | Mode in iSolarCloud app |
   |---|---|
   | 160 | Fast charging |
   | 161 | PV surplus charging |
   | 162 | Scheduled charging (amount/time) |
   | 163 | Custom charging |

   Verified by switching modes in the app; the inverter picks up a change after about one minute.
   Register 21321 in the wallbox stays the same when the mode changes – it is a current value (see below), not the mode.
3. **Charging current limit** = inverter holding register **33544** in 0.1 A (160 = 16.0 A → 3 × 230 V × 16 A ≈ 11 kW).
4. The **inverter LAN port accepts only one Modbus connection** – see [One connection only](#one-connection-only-important) below. The wallbox itself accepted a second connection next to HA.
5. The wallbox is reported to close idle connections after ~60 s → poll at least one sensor every ≤ 30 s.

## Registers (HA addresses, 0-based)

### Wallbox – unit 2, port 502

| Register | Function | Meaning | Type | Status |
|---|---|---|---|---|
| 21299 | input | Total charged energy | uint32, low word first, Wh | ✅ matches device |
| 21302 / 21304 / 21306 | input | Current L1 / L2 / L3 | uint16 × 0.1 A | ⏳ 0 while idle |
| 21307 | input | Charging power | uint32, low word first, W | ⏳ 0 while idle |
| 21309 | input | Energy of current/last session | uint32, low word first, Wh | ⏳ |
| 21316 | input | State: 1 idle, 2 standby, 3 charging, 4 paused (charger), 5 paused (vehicle), 6 finished, 8 disabled, 9 fault | uint16 | ✅ 1 = idle |
| 21321 | input | Available charging current | uint16 × 0.1 A | ✅ 161 = 16.1 A |
| 21218–21234 | input | Firmware version (ASCII) | | read |
| 21261 / 21262 / 21263 | input | Nominal 230 V / max 32.0 A / min 6.0 A | | read |
| 21271 / 21272 | input | Min / max power 4140 W / 22080 W | | read |
| 21224–21229 | holding | Wallbox clock (YY MM DD hh mm ss, UTC) | | read |
| 21233–21239 | holding | WLAN SSID (ASCII) | | read |

Register meanings for 21302–21321 follow the register list in the
[mkaiser project](https://github.com/mkaiser/Sungrow-SHx-Inverter-Modbus-Home-Assistant) (branch `proper-ha-integration`, `doc/wallbox_registers.md`).
⏳ = not yet confirmed during a real charging session – reports welcome.

### Inverter – unit 1, LAN port 502

| Register | Function | Meaning |
|---|---|---|
| 33540 | holding | Wallbox charging mode (160–163, see above) |
| 33544 | holding | Wallbox current limit, 0.1 A |

## Files

| File | Purpose |
|---|---|
| [`packages/sungrow_wallbox.yaml`](packages/sungrow_wallbox.yaml) | HA package: Modbus sensors, mode/state as text, monthly/yearly utility meters |
| [`examples/add_to_inverter_hub.yaml`](examples/add_to_inverter_hub.yaml) | The two inverter sensors (mode, current limit) to paste into your existing inverter hub |
| [`tools/wallbox_scan.sh`](tools/wallbox_scan.sh) | Read-only register scanner (bash only, runs in the HA Terminal add-on) |

## Installation

1. Find the wallbox IP in your router (it is the device in WLAN, not the inverter) and give it a fixed IP.
2. Optional: test it from the HA terminal: `bash wallbox_scan.sh <WALLBOX_IP> 2`
   – register 21299 should show your total energy (Wh, low word first).
3. Copy `packages/sungrow_wallbox.yaml` to `/config/packages/` and replace `WALLBOX_IP`.
4. Add the two inverter sensors from [`examples/add_to_inverter_hub.yaml`](examples/add_to_inverter_hub.yaml)
   (charging mode 33540, current limit 33544) to the Modbus hub **you already use for the inverter**
   (mkaiser package: hub `SungrowSHx`). **Do not create a second hub for the inverter.**
5. Make sure packages are enabled in `configuration.yaml`:
   ```yaml
   homeassistant:
     packages: !include_dir_named packages
   ```
6. Developer tools → YAML → Check configuration → Restart.

## How the registers were found

1. Scan idle: `bash wallbox_scan.sh <IP> 2 > idle.txt`
2. Change one thing (charging mode in the app, start a charge) and scan again: `> after.txt`
3. `diff idle.txt after.txt` – whatever changes (besides the clock) is your register.

That is how it turned out that the mode does **not** change anything in the wallbox – and is found in the inverter instead.

## One connection only (important)

The Sungrow inverter **LAN port accepts exactly one Modbus TCP connection**. What happened here:

- Version 1.0 of this package opened a **second hub** to the inverter LAN port for registers 33540/33544.
  Together with the existing mkaiser hub that meant two clients on a one-client port.
- After Home Assistant restarts the LAN port then **refused every new connection**
  (`[Errno 104] Connection reset by peer` / `Connect call failed`) – the TCP connection is accepted
  and immediately reset on the first request.
- This state did **not** clear by waiting (more than 13 hours without any access) or by restarting the router
  (network link down for several minutes). Shutting down/booting via the iSolarCloud app is not expected to help
  either – according to the manual it only stops the power stage, the communication keeps running.
- Temporary workaround: the inverter also answers on its second network interface (in this setup an
  Espressif/WLAN device). It delivers almost everything, but **not** the meter phase voltages/currents
  (registers 5740–5745) and some version strings.

**Recommendations**

1. Only **one** client per inverter LAN port – put 33540/33544 into your existing hub (that is what v1.1 does).
2. Do not run test tools (scanners, `nc`, other integrations) against the inverter LAN port while HA is connected.
3. If several clients need the inverter (HA, evcc, …), put a **Modbus proxy** in between, e.g. the
   [modbus-proxy add-on](https://github.com/Akulatraxas/ha-modbusproxy): the proxy keeps the one connection to the inverter,
   all clients talk to the proxy. ⏳ *Being tested here – results will be added.*
4. To clear a locked LAN port the manual's full disconnect is expected to be needed: stop via app,
   AC breaker off, DC switch off, battery switch off, wait, switch on again. ⏳ *Result will be added.*

## Limitations

- Read-only. Writing (start/stop, current) is not tested and not recommended without official documentation.
- Only one tested device/firmware so far.
- Not affiliated with Sungrow. Use at your own risk.

---

## Deutsch

Liest die **Sungrow AC22E-01** lokal in Home Assistant aus (Zählerstand, Ladeleistung, Status, Phasenströme) – **nur lesen**, ohne Cloud.

Wichtigste Erkenntnisse:
- Die Wallbox antwortet an ihrer **eigenen WLAN-IP auf Port 502, Unit 2** (normales Modbus TCP, kein TLS nötig – getestet mit Firmware LE-01.1E1.001.901.25).
- Der **Lademodus steht im Wechselrichter**, Holding-Register **33540**: 160 Schnellladen, 161 PV-Überschuss, 162 Terminiert, 163 Benutzerdefiniert.
- **Ladestrom-Grenze**: Wechselrichter-Register **33544** in 0,1 A.
- Der LAN-Port des Wechselrichters erlaubt **nur eine** Modbus-Verbindung. Deshalb gehören die beiden
  Wechselrichter-Register **in den vorhandenen Wechselrichter-Hub** (Datei `examples/add_to_inverter_hub.yaml`),
  **kein zweiter Hub**. Ein zweiter Client hat hier den LAN-Port so blockiert, dass er nach HA-Neustarts jede
  Verbindung abgewiesen hat (Errno 104) – auch nach vielen Stunden Ruhe und einem Router-Neustart.
  Für mehrere Clients: Modbus-Proxy dazwischen. Details siehe „One connection only“.

Installation: siehe oben (Schritt 1–6), Register-Tabelle gilt genauso.
Erfahrungen mit anderen Firmware-Ständen gern als Issue melden.

## Changelog

- **1.1 (2027-01-01)** – inverter registers 33540/33544 moved out of the package into
  `examples/add_to_inverter_hub.yaml` (no second hub anymore); new section "One connection only";
  tested setup corrected (inverter via LAN port).
- **1.0 (2026-12-28)** – first release.

## License

MIT – see [LICENSE](LICENSE).
