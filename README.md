# Mac Temp

Your Mac's temperature in the menu bar, with a chart of the last hour, day or week, what's causing the heat, and an alert when your Mac overheats.

## Install

You need a Mac with Apple silicon and macOS 14 or later. It was built and tested on an M2 MacBook Air with macOS 27.

```bash
git clone https://github.com/WillBiloski/mac-temp.git
cd mac-temp
bash install.sh
```

If it says Apple's command line tools are missing, run `xcode-select --install` first.

A thermometer and a temperature appear in the menu bar. macOS asks whether Mac Temp may send notifications: choose **Allow** to be told when your Mac overheats. The app itself is in the `Applications` folder inside your home folder. To update, run `git pull` and then `bash install.sh` again; your history is kept.

To start it automatically, click the temperature, then the gear, then **Open at Login**. The chart only has readings from while the app was running.

**Uninstall:** `bash uninstall.sh`. This deletes the history too.

## Use

Click the temperature to open the panel. Point at the chart to read off any moment. The gear has °F or °C, Open at Login, the history file and Quit.

| What you see | What it means |
| --- | --- |
| Chip | The hottest spot on the chip, averaged over the last 30 seconds. The menu bar shows this too |
| Battery | The hottest part of the battery. It changes slowly |
| Not overheating / Getting warm / Overheating | What macOS itself reports about heat |
| Red areas on the chart | macOS was slowing the Mac down to cool it |
| Green strip along the bottom | The battery was charging, which warms it. Being plugged in with a full battery doesn't count |
| Busiest app, when you point at the chart | What used the most CPU then. Saved only while the Mac is hot: 194°F (90°C) or more, or when macOS reports heat |
| Gaps in the lines | The Mac was asleep, or Mac Temp wasn't running |
| Using the most CPU now | The likely cause. As in Activity Monitor, 100% is one CPU core kept busy. **Quit** closes an app after asking you once. macOS's own background tasks don't have it |

## Good to know

* **A high number alone isn't overheating.** Chips are built to run hot, and short peaks around 200°F (95°C) are common under load. Overheating is when macOS has to slow the Mac down, and that is what the red areas show.
* **Alerts** come once each time your Mac starts overheating, not for high temperatures alone. If it cools down and overheats again within 10 minutes, you aren't told twice. To turn alerts off or on, use System Settings > Notifications > Mac Temp.
* **Other apps may show less.** Many show an average, or sensors further from the CPU cores.
* **Zooming out keeps the peaks.** It takes a reading every 10 seconds. Each point on the chart is the hottest one in its 30 seconds (hour), 10 minutes (day) or hour (week).
* **History** is one week, in `~/Library/Application Support/MacTemp/history.csv`. Open it in any spreadsheet. Times are UTC and temperatures °C. `heat_pressure` is 0 normal, 1 warm, 2 slowed down, 3 critical. `busiest_app` is empty while the Mac is cool. Nothing is sent anywhere.
* **Can't see the icon?** On a full menu bar, macOS hides icons that don't fit. Quit one you don't need, or ⌘-drag icons to reorder them.
* Apple doesn't document how to read these sensors, so a macOS update could break it.

## Files

| File | What it is |
| --- | --- |
| `Sensors.swift` | Reads the temperatures and the heat pressure |
| `History.swift` | Saves readings and prepares them for the chart |
| `BusyApps.swift` | Finds what's using the CPU |
| `Alerts.swift` | The overheating alert |
| `Panel.swift` | The panel and the chart |
| `main.swift` | The menu bar icon |
| `test.sh`, `tests/` | Tests for `History.swift` and `BusyApps.swift` |
| `install.sh`, `uninstall.sh` | Set up, remove |

## License

[MIT](LICENSE). Free to use, change and share.
