# Sungrow AC22E wallbox → Home Assistant (local, read-only Modbus TCP)

Read the **Sungrow AC22E-01** wallbox locally in Home Assistant – energy meter, charging power,
state, currents – plus the **charging mode**, which (surprisingly) lives in the inverter, not in the wallbox.
No cloud, no extra hardware, no custom integration: just the built-in HA `modbus` integration.

🇩🇪 [Ausführliche deutsche Beschreibung weiter unten](#deutsch)

> **Read-only.** Nothing in this repo writes to the wallbox or the inverter.
> Starting/stopping a charge or changing the current is **not** covered.

## Tested setup

| | |
|---|---|
| Wallbox | Sungrow AC22E-01, firmware `LE-01.1E1.001.901.25` |
| Inverter | Sungrow SH10RT-20 hybrid, battery SBR096 |
| Communication | WiNet-S dongle on the inverter; wallbox and battery are on the inverter's **COM1** bus |
| Home Assistant | 2026.12 (HA OS) |
| Inverter integration | [mkaiser Sungrow-SHx-Inverter-Modbus-Home-Assistant](https://github.com/mkaiser/Sungrow-SHx-Inverter-Modbus-Home-Assistant) |

If you have a different firmware or setup, please open an issue with your results – that is the most useful thing to collect right now.

## Key findings

1. **The wallbox data comes through the WiNet-S dongle, Modbus TCP port 502, unit/slave ID 2.**
   The WiNet-S web interface (device list) shows the wallbox on **COM1** with device address 248 and
   **forwarding address 2** – that forwarding address is the unit ID you use in HA.
   Inverter = forwarding address 1, battery = 3.
   ✅ Verified: register 21299 returns the identical value on the WiNet-S WLAN IP and on its LAN (cable) IP.
   ⏳ Not tested: whether the wallbox's *own* WLAN IP also answers Modbus.
   *(Correction: versions ≤ 1.1.1 said the wallbox answers "at its own WLAN IP". The IP used here turned out to be the WiNet-S.)*
2. **The charging mode is stored in the inverter**, holding register **33540** (unit 1):

   | Code | Mode in iSolarCloud app |
   |---|---|
   | 160 | Fast charging |
   | 161 | PV surplus charging |
   | 162 | Scheduled charging (amount/time) |
   | 163 | Custom charging |

   Verified by switching modes in the app; the inverter picks up a change after about one minute.
   Register 21321 stays the same when the mode changes – it is a current value (see below), not the mode.
3. **Charging current limit** = inverter holding register **33544** in 0.1 A (160 = 16.0 A → 3 × 230 V × 16 A ≈ 11 kW).
4. The **inverter's internal LAN port accepts only one Modbus connection** – see [One connection only](#one-connection-only-important) below.
5. Connections may be closed when idle → poll at least one sensor every ≤ 30 s.

## Registers (HA addresses, 0-based)

### Wallbox – unit 2, port 502 (via WiNet-S)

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

### Inverter – unit 1, port 502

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

1. Find the **WiNet-S** IP in your router and give it a fixed IP. Prefer the WiNet-S **LAN (cable)** connection if you have one.
   You can check the device list in the WiNet-S web interface (`https://<WINET_IP>`, operator account) – the wallbox should appear there.
2. Optional: test it from the HA terminal: `bash wallbox_scan.sh <WINET_IP> 2`
   – register 21299 should show your total energy (Wh, low word first).
3. Copy `packages/sungrow_wallbox.yaml` to `/config/packages/` and replace `WINET_IP`.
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

The Sungrow inverter's **internal LAN port accepts exactly one Modbus TCP connection**. What happened here:

- Version 1.0 of this package opened a **second hub** to the inverter LAN port for registers 33540/33544.
  Together with the existing mkaiser hub that meant two clients on a one-client port.
- After Home Assistant restarts the LAN port then **refused every new connection**
  (`[Errno 104] Connection reset by peer` / `Connect call failed`) – the TCP connection is accepted
  and immediately reset on the first request.
- This state did **not** clear by waiting (more than 13 hours without any access) or by restarting the router.
- Temporary workaround: read the inverter through the **WiNet-S** instead. It delivers almost everything, but **not**
  the meter phase voltages/currents (registers 5740–5745, HA logs `isError True`) and some version strings.

**Recommendations**

1. Only **one** client per inverter LAN port – put 33540/33544 into your existing hub (that is what v1.1 does).
2. Do not run test tools (scanners, `nc`, other integrations) against the inverter LAN port while HA is connected.
3. If several clients need the inverter (HA, evcc, …), put a **Modbus proxy** in between, e.g. the
   [modbus-proxy add-on](https://github.com/Akulatraxas/ha-modbusproxy): the proxy keeps the one connection to the inverter,
   all clients talk to the proxy. ⏳ *Being tested here – results will be added.*
4. To clear a locked LAN port the manual's full disconnect is expected to be needed: stop via app,
   AC breaker off, DC switch off, battery switch off, wait, switch on again. ⏳ *Result will be added.*

## WiNet-S without WLAN

If the WiNet-S is connected by cable, it uses LAN first (Sungrow manual: *"When both Wi-Fi mode and LAN mode are enabled,
the system prioritizes LAN mode"*). Switching the WLAN client mode off is only possible in the WiNet-S web interface
with the installer/admin account (System → Port parameters → WLAN); the operator account `user` does not show it.
The router alternative: restrict WLAN access to known devices (MAC filter) and leave the WiNet-S out.
⏳ *Asked Sungrow support whether the wallbox needs its own network connection at all when it is on COM1 – answer will be added.*

## Utility meters and the year change

The package counts monthly/yearly energy with `utility_meter` on the **total** energy sensor
(`sensor.wallbox_energy_total`) with `periodically_resetting: false`.

- ✅ **Year change 2026 → 2027 verified** on this setup: the yearly meter reset to 0 at 00:00,
  the previous year is kept in the attribute `last_period`, the monthly meter reset as well.
- ✅ **Day change verified** on this HA (daily `utility_meter`s of the energy dashboard, 02.01.2027 00:00 local time).
  Note: `last_reset` is stored in **UTC** – `2027-01-01T23:00:00+00:00` is midnight in Central Europe.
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
- ⚠️ **Calculated sources can spike.** A template source that adds up several Modbus totals (e.g. mkaiser's
  `total_consumed_energy`) can jump up for a few seconds while the totals are read one after another.
  A meter with `periodically_resetting: false` counts every such spike. Filter the source first – e.g. a trigger-based
  template sensor that only takes a value after it has been stable for 1 minute and only if it is higher than before.

## Limitations

- Read-only. Writing (start/stop, current) is not tested and not recommended without official documentation.
- Only one tested device/firmware so far.
- Not affiliated with Sungrow. Use at your own risk.

---

## Deutsch

### Worum es geht

Dieses Projekt liest die Wallbox **Sungrow AC22E-01** lokal in Home Assistant aus: Zählerstand, Ladeleistung,
Status, Phasenströme und den **Lademodus**. Es braucht keine Cloud, keine zusätzliche Hardware und keine eigene
Integration, nur die in HA eingebaute `modbus`-Integration.

> **Nur lesen.** Nichts in diesem Projekt schreibt in die Wallbox oder den Wechselrichter.
> Laden starten/stoppen oder den Ladestrom ändern ist **nicht** enthalten.

### Getesteter Aufbau

| | |
|---|---|
| Wallbox | Sungrow AC22E-01, Firmware `LE-01.1E1.001.901.25` |
| Wechselrichter | Sungrow SH10RT-20 (Hybrid), Batterie SBR096 |
| Kommunikation | WiNet-S-Stick am Wechselrichter; Wallbox und Batterie hängen am **COM1** des Wechselrichters |
| Home Assistant | 2026.12 (HA OS) |
| Wechselrichter-Integration | [mkaiser Sungrow-SHx-Inverter-Modbus-Home-Assistant](https://github.com/mkaiser/Sungrow-SHx-Inverter-Modbus-Home-Assistant) |

### Die wichtigsten Erkenntnisse

1. **Die Wallbox-Daten kommen über den WiNet-S, Modbus TCP Port 502, Unit 2.**
   In der Weboberfläche des WiNet-S (Geräteliste) steht die Wallbox an **COM1**, Geräteadresse 248,
   **Weiterleitungsadresse 2**. Diese Weiterleitungsadresse ist die Unit-ID in HA.
   Wechselrichter = 1, Batterie = 3.
   ✅ Geprüft: Register 21299 liefert über die WLAN-IP und über die LAN-IP (Kabel) des WiNet-S denselben Wert.
   ⏳ Nicht getestet: ob die Wallbox auch an ihrer **eigenen** WLAN-IP Modbus beantwortet.
   *(Korrektur: Bis Version 1.1.1 stand hier „an ihrer eigenen WLAN-IP“. Die verwendete IP war tatsächlich der WiNet-S.)*
2. **Der Lademodus steht im Wechselrichter**, Holding-Register **33540** (Unit 1):
   160 = Schnellladen, 161 = PV-Überschuss, 162 = Terminiert (Menge/Zeit), 163 = Benutzerdefiniert.
   Geprüft durch Umschalten in der App; der Wechselrichter übernimmt die Änderung nach etwa einer Minute.
   Register 21321 in der Wallbox ändert sich dabei nicht – es ist ein Stromwert, nicht der Modus.
3. **Ladestrom-Grenze** = Wechselrichter-Register **33544** in 0,1 A (160 = 16,0 A → 3 × 230 V × 16 A ≈ 11 kW).
4. Der **interne LAN-Port des Wechselrichters erlaubt nur eine einzige Modbus-Verbindung** (siehe unten).
5. Leerlaufende Verbindungen können getrennt werden → mindestens einen Sensor alle ≤ 30 s abfragen.

### Register

Die Register-Tabellen oben gelten genauso (Adressen wie in HA, ab 0 gezählt).
⏳ = noch nicht bei einem echten Ladevorgang bestätigt – Rückmeldungen willkommen.

### Installation Schritt für Schritt

1. **IP des WiNet-S** im Router suchen und fest vergeben. Wenn möglich den WiNet-S per **LAN-Kabel** anschließen.
   In der Weboberfläche des WiNet-S (`https://<WINET_IP>`, Betreiber-Konto) sieht man in der Geräteliste, ob die Wallbox dort auftaucht.
2. Optional im HA-Terminal testen: `bash wallbox_scan.sh <WINET_IP> 2`
   – Register 21299 muss den Gesamtzählerstand zeigen (Wh, niedriges Wort zuerst).
3. `packages/sungrow_wallbox.yaml` nach `/config/packages/` kopieren und `WINET_IP` ersetzen.
4. Die zwei Wechselrichter-Sensoren aus `examples/add_to_inverter_hub.yaml` (Lademodus 33540, Stromgrenze 33544)
   in den **vorhandenen** Modbus-Hub des Wechselrichters eintragen (mkaiser: Hub `SungrowSHx`).
   **Keinen zweiten Hub zum Wechselrichter anlegen.**
5. Prüfen, ob Packages in der `configuration.yaml` aktiviert sind (siehe Beispiel oben).
6. Entwicklerwerkzeuge → YAML → Konfiguration prüfen → Neu starten.

### Wie die Register gefunden wurden

1. Im Leerlauf scannen: `bash wallbox_scan.sh <IP> 2 > leer.txt`
2. Eine Sache ändern (Lademodus in der App, Ladung starten) und nochmal scannen: `> danach.txt`
3. `diff leer.txt danach.txt` – was sich (außer der Uhr) ändert, ist das gesuchte Register.

So kam heraus, dass der Modus in der Wallbox **nichts** ändert und stattdessen im Wechselrichter steht.

### Nur eine Verbindung zum Wechselrichter (wichtig)

- Version 1.0 hat einen **zweiten Hub** zum LAN-Port des Wechselrichters geöffnet. Zusammen mit dem mkaiser-Hub
  waren das zwei Clients an einem Port, der nur einen verträgt.
- Danach hat der LAN-Port nach HA-Neustarts **jede neue Verbindung abgewiesen** (`Errno 104 Connection reset by peer`):
  Die Verbindung wird angenommen und bei der ersten Anfrage sofort zurückgesetzt.
- Das ging **nicht** weg durch Warten (über 13 Stunden ohne Zugriff) und auch nicht durch einen Router-Neustart.
- Übergangslösung: den Wechselrichter über den **WiNet-S** lesen. Das liefert fast alles, aber **nicht** die
  Phasenspannungen/-ströme des Zählers (Register 5740–5745, im HA-Log `isError True`) und einige Versionsangaben.

**Empfehlungen:**
1. Nur **ein** Client pro LAN-Port – 33540/33544 in den vorhandenen Hub (so macht es Version 1.1).
2. Keine Test-Werkzeuge (Scanner, `nc`, andere Integrationen) gegen den LAN-Port laufen lassen, solange HA verbunden ist.
3. Brauchen mehrere Programme den Wechselrichter (HA, evcc …): einen **Modbus-Proxy** dazwischen, z. B. das
   [modbus-proxy Add-on](https://github.com/Akulatraxas/ha-modbusproxy). ⏳ *Wird hier getestet.*
4. Ein gesperrter LAN-Port braucht vermutlich die vollständige Abschaltung laut Anleitung: Stopp in der App,
   AC-Schalter aus, DC-Schalter aus, Batterieschalter aus, warten, wieder einschalten. ⏳ *Ergebnis folgt.*

### WiNet-S ohne WLAN

Ist der WiNet-S per Kabel angeschlossen, nimmt er zuerst das LAN (laut Sungrow-Anleitung hat der LAN-Modus Vorrang).
Den WLAN-Modus ganz abschalten kann man nur in der Weboberfläche des WiNet-S mit dem **Installateur-/Admin-Konto**
(System → Portparameter → WLAN); mit dem Betreiber-Konto `user` ist der Schalter nicht sichtbar.
Alternative im Router: WLAN-Zugang auf bekannte Geräte beschränken (MAC-Filter) und den WiNet-S nicht zulassen.
⏳ *Beim Sungrow-Support angefragt, ob die Wallbox überhaupt eine eigene Netzwerkverbindung braucht, wenn sie an COM1 hängt.*

### Zähler und Jahreswechsel

Das Paket zählt Monat und Jahr mit `utility_meter` auf dem **Gesamtzähler** (`sensor.wallbox_energy_total`)
mit `periodically_resetting: false`.

- ✅ **Jahreswechsel 2026 → 2027 geprüft:** Jahres- und Monatszähler sind um 00:00 sauber auf 0 gegangen,
  das Vorjahr steht im Attribut `last_period`.
- ✅ **Tageswechsel geprüft** an diesem HA (Tageszähler der Energie-Auswertung, 02.01.2027, 00:00 Ortszeit).
  Hinweis: `last_reset` steht in **UTC** – `2027-01-01T23:00:00+00:00` ist Mitternacht in Deutschland.
- Warum `periodically_resetting: false`: Der Zähler rechnet *neuer Wert − letzter gespeicherter gültiger Wert*
  (`last_valid_state`). Nach einem Neustart oder kurzen Ausfall der Quelle geht nichts verloren – die Differenz
  wird bei der nächsten Änderung nachgezählt.
- Quellen mit langem `scan_interval` (z. B. 600 s) ändern sich nur alle paar Minuten – der Zähler dann auch. Das ist normal.
- ⚠️ **Bei einem bestehenden Zähler nicht einfach die `source` wechseln.** Er behält den `last_valid_state` der
  **alten** Quelle und zählt beim ersten Wert der neuen Quelle den ganzen Zählerstand als Verbrauch
  (hier gesehen: +1349 kWh auf einmal). Wenn es sein muss: **nach** der ersten Änderung der neuen Quelle mit
  `utility_meter.calibrate` korrigieren oder einen neuen Zähler mit neuer `unique_id` anlegen.
- ⚠️ **Berechnete Quellen können Spitzen haben.** Ein Template, das mehrere Modbus-Gesamtzähler zusammenrechnet
  (z. B. `total_consumed_energy` bei mkaiser), springt für ein paar Sekunden hoch, während die Werte nacheinander
  gelesen werden. Ein Zähler mit `periodically_resetting: false` zählt jede dieser Spitzen mit. Deshalb die Quelle
  vorher filtern – z. B. mit einem Trigger-Template, das einen Wert erst übernimmt, wenn er 1 Minute stabil ist,
  und nur, wenn er höher ist als vorher.

### Grenzen

- Nur lesen. Schreiben (Start/Stopp, Strom) ist nicht getestet und ohne offizielle Doku nicht empfohlen.
- Bisher nur ein Gerät mit einer Firmware getestet.
- Kein offizielles Sungrow-Projekt. Nutzung auf eigene Gefahr.

Erfahrungen mit anderen Firmware-Ständen oder Aufbauten gern als Issue melden.

## Changelog

- **1.1.2 (2027-01-02)** – Correction: the Modbus IP is the **WiNet-S** (wallbox on COM1, forwarding address 2),
  not the wallbox's own WLAN IP; placeholder in the package renamed to `WINET_IP` (no functional change).
  New sections "WiNet-S without WLAN", day change and spikes of calculated sources. Much more detailed German section.
- **1.1.1 (2027-01-01)** – README only: year change verified; new section "Utility meters and the year change"
  (why `periodically_resetting: false`, warning about switching the source of an existing meter). No code changes.
- **1.1 (2027-01-01)** – inverter registers 33540/33544 moved out of the package into
  `examples/add_to_inverter_hub.yaml` (no second hub anymore); new section "One connection only";
  tested setup corrected (inverter via LAN port).
- **1.0 (2026-12-28)** – first release.

## License

MIT – see [LICENSE](LICENSE).
