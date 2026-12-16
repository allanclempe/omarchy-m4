# Draft comment: omacom/omarchy-pkgs#4599 (`aurora-audio: J713 (MacBook Air 13" M4) speakers tested with speakersafetyd 3.0.0 — request to ungate like J604`)

Status: held for Allan's explicit go-ahead before posting.

## Comment

Thanks for testing and sharing the measurements, and thanks to @d3d0n for posting the `AID37` vs `AID13`/`AID20` comparison.

I'd recommend not shipping a `j413.conf`-derived `speakersafetyd` profile or taking a J604-style PR for J713:

- **Tighter thermal and excursion limits:** Per @d3d0n's comparison of macOS 27.2.1 (`26B131`) `Tunings/AID37` (`lsm2`) against `AID13`/`AID20` (`spp3`), J713's coil limits are `120 °C` soft / `135 °C` hard (vs `140 °C` on J413) and the woofer excursion limit is tighter (`0.378–0.40 mm` vs `0.45 mm`, `≈521 Hz` vs `≈456 Hz`). While `speakersafetyd` did start limiting the woofers at `t_limit − t_window` (`120 °C`, holding `123.3 °C` at 100% in your run), setting `t_limit = 140 °C` still puts the hard ceiling above Apple's `135 °C` hard limit.
- **Different tweeter driver:** J713 uses a different tweeter (`≈2.3 kHz` resonance, coil `140 K/W`, `1.47 s` in `AID37`) than J413 (`≈560 Hz`, `104.9 K/W`, `3.9 s` in `AID13`/`AID20`). The proposed `j413.conf` models the tweeter coil at `104.9 K/W` / `1.85 s`, which under-reads fast coil heating even though its total coil + magnet resistance (`≈305 K/W`) is conservative in steady state.

The supported path for J713 is `speakerguardd` v2 in #2560 (`speakerguardd-v2` / `aurora-speaker-upgrade`), which uses J713's native `AID37` / `lsm2` protection and voicing (matching `AID42` / J813, qualified in aurora-silicon/speakerguardd#309). Three J713 `AID37` rows on `speakerguardd@30876bef` and Omarchy Edge (`linux-aurora 7.3.0.aurora11-1`) are already posted on #2560 (@neilofneils404, @d3d0n, @pennies), covering `--check`, `run`, L/R playback, 100% music with zero amp faults, suspend/wake, and reboot.

Please follow #2560 for J713 speaker support; maintainers may want to close this issue in favour of #2560.
