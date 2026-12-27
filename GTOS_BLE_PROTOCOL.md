
## Confirmed on the real device, 2026-12-27

Dump taken with nRF Connect for Mobile on the iPhone, watch advertising as
GT4 Pro-1 at -56 dBm. Everything below was read off the wire, not inferred.

Services present:

| Service | Characteristics | Notes |
|---|---|---|
| 180F battery | 2A19 | read, has 0x2902 |
| 180A device info | 2A25, 2A27, 2A26, 2A28 | serial, hardware, firmware, software. No 2A29 or 2A24 |
| FF10 | FFF1 | no descriptor |
| FF12 | FF13, FF14 | FF14 has 0x2902 |
| FF00 | FF01, FF02 | FF01 has 0x2902 |
| 6E400001 | 6E400003, 6E400002 | Nordic UART. TX notify, RX write |

Two facts that correct the earlier document:

1. **The NUS UUIDs end in `...DCCA9F`, not the standard `...DCCA9E`.** The
   standard Nordic UART service is `6E400001-B5A3-F393-E0A9-E50E24DCCA9E`.
   This watch advertises the same base with a final byte of `9F`. Matching on
   the standard UUID silently finds nothing. The bridge now uses `9F`.
2. **There is no 180D heart rate service.** Standard 0x2A37 is absent, so no
   generic app will ever show bpm from this watch. Heart rate has to come over
   the vendor channel, decoded by hand, or not at all.

Values already read: battery 25 percent, firmware 1.0.0.04, serial 10000.

Unsolicited frame seen on 6E400003 without sending anything:
`FD 00 05 18 05 06`. Header FD, command 00, then four bytes.

### Connection behaviour

The watch dropped the link three times in under two minutes, each time after
roughly 11 to 15 seconds, with no data exchanged. Suspects, in order:

- it wants a handshake before it holds a session open
- a phone app (Olywear or Hryfine) still bonded and fighting for the link
- an idle timeout shorter than iOS expects

Any client has to treat short-lived connections as normal and reconnect.

### Still unknown

- whether FF01, FF14 or 6E400003 carry the step count, and in what frame layout
- whether FFF1 or FF13 accept the face-transfer payload
- the meaning of command 0x00 and of the four bytes after it
- the write format for a request; nothing has been written to the watch yet

Nothing in this file is a guess dressed as a fact. Everything in the table above
was in the advertisement or the GATT discovery log.
