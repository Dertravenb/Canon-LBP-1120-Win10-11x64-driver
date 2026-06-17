# Windows XP USB capture findings

The Windows XP Canon LBP-1120 captures supplied on 2026-06-10 were parsed with
`tools/analyze_xp_usb_capture.py`. All 11 captures pass the automated capture
verification.

Confirmed protocol properties:

- USB VID/PID: `04A9:262B`; printer-class bulk OUT `0x01`, bulk IN `0x82`.
- A4 CAPT geometry: left `112`, top `120`, line `592` bytes, printable height
  `6778`, physical paper raster `4960 x 7015`.
- The original driver keeps one CAPT job open for every page in a document.
- Every page uses `SET_PAGE`, `SET_PARAM_1`, raster data, then `SET_PARAM_2`.
- Raster records are at most approximately 32 KiB; the Windows test page uses
  eight records with a largest observed record of `32452` bytes.
- Before raster records, the driver checks `A0 E0` and waits while bit `0x08`
  is set in reply byte 4.
- After all pages, the driver polls status until the completed-page counter
  reaches the document page count, then sends `A9 E0` (`JOB_END`) and waits for
  its acknowledgement.

Driver 5.2.0 implements these captured behaviors. It renders XPS one page at a
time directly in memory, sends all document pages through one CAPT/USB session,
and reports success only after the printer confirms the full page count.
