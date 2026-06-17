CANON LASER SHOT LBP-1120 CONTROL CENTER 5.2.0
==============================================

Unofficial user-mode CAPT driver for Canon LASER SHOT LBP-1120
(USB VID_04A9&PID_262B) on Windows 10/11 x64.

WHAT IT DOES
------------
- Adds a Windows printer named "Canon LASER SHOT LBP-1120".
- Accepts print jobs from the standard Print dialog in Word, PDF viewers,
  browsers, and other applications.
- Uses a retained Windows XPS queue on the local NUL: port instead of the old
  127.0.0.1:9112 TCP port; no network socket or firewall rule is required.
- Uses `Microsoft XPS Document Writer v4` on Windows 10/11.
- Runs through the automatic Windows service `CanonLbp1120Service`, even when no
  user is logged in.
- Converts Windows XPS jobs into the printer's native 1-bit 600 x 600 dpi raster.
- Uses optimized lossless SCoA compression: text and raster rows are not dropped.
- Decodes every generated CAPT page before USB transfer and validates all 6968 rows.
- Verifies source fitting, all four edges, and the final printable bottom row in
  the built-in self-test.
- Sends the document through one CAPT/USB session and preserves pending jobs when
  the printer is powered off or disconnected.
- Provides a minimal Control Center: print test page, check CAPT status, open
  the system queue, restart print services, create a diagnostic ZIP, run offline
  stress tests, and open the service log.
- Quarantines corrupted XPS jobs after the configured retry count so the rest of
  the queue keeps moving.
- Writes USB, paper, CAPT, queue, and service events to the Windows Application log.
- Creates an anonymized diagnostic ZIP without document names or private history.

INSTALL OR UPDATE
-----------------
1. Run `Setup-Canon-LBP1120.exe`.
2. Confirm the administrator prompt.
3. Setup stops the previous version, updates files, and verifies the system queue.
4. Print to "Canon LASER SHOT LBP-1120" from any application.

Windows 10/11 x64 is the supported target. XPS Services must be enabled; Setup
tries to enable them automatically.

WORD, PDF, AND PAGE SIZE
------------------------
Open the document in its normal application, click Print, and select
"Canon LASER SHOT LBP-1120".

The queue renders A4 at 600 dpi. The LBP-1120 physical raster area is smaller
than full A4: approximately 200.5 x 286.9 mm. To avoid clipping, the page is
geometrically fitted into that printable area. Rasterization and SCoA encoding
remain 600 dpi and lossless; there is no 2x2 or 4x4 detail-reduction mode.

IF THE PRINTER IS NOT CONNECTED
-------------------------------
The document remains in the Windows system queue. The service checks the USB
connection every 10 seconds and starts printing automatically when the printer
appears.

IF PRINTING DOES NOT WORK
-------------------------
1. Check paper, cover, cartridge, power, and the USB cable.
2. Close old Canon CAPT Status Window applications if they are running.
3. In Control Center, click "Check CAPT Status".
4. Click "Create Diagnostic ZIP".
5. For an automatic service, queue, and renderer check, run
   "Verify Canon LBP-1120 Installation" from the Start menu.

LIMITATIONS
-----------
- This is not an official Canon kernel driver and it is not signed by Canon. It
  uses the Windows inbox USB printer-class driver and a user-mode CAPT bridge.
- It supports LASER SHOT LBP-1120 only, not i-SENSYS LBP112 or D1120.
- USB is supported; the parallel port is not supported.
- Final physical output must be verified with a connected printer.
- Windows SmartScreen may show a warning until the binaries are signed with a
  trusted commercial certificate.

REMOVAL
-------
Open Windows Settings > Apps and uninstall
"Canon LASER SHOT LBP-1120 Bridge".

SOURCES AND LICENSE
-------------------
GPL-2.0-or-later. This implementation builds on public CAPT/SCoA research:

https://github.com/andgineer/lbp-1120-cups
https://github.com/aformusatii/capt-0.1
https://github.com/roginvs/canon-capt
https://github.com/agalakhov/captdriver
https://github.com/caxapyk/capt_lbp810-1120
