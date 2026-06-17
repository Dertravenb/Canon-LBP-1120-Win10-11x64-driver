# Canon LASER SHOT LBP-1120 Windows x64 CAPT bridge

An installable user-mode print driver for **Canon LASER SHOT LBP-1120**
(`USB VID_04A9&PID_262B`) on Windows 10/11 x64.

Setup creates a Windows printer named `Canon LASER SHOT LBP-1120`. Applications
print to a standard XPS-based queue; an automatic Windows service renders every page at
600 dpi, converts it to the printer's monochrome raster, losslessly encodes old
SCoA/CAPT, and streams it through the Windows USB printer-class device.

## Version 5.2.0

- Replaces the loopback TCP port `127.0.0.1:9112` with a retained Windows XPS
  spool queue on the local `NUL:` port. The service reads only this printer's
  completed spool jobs through the Win32 Print API.
- Uses `Microsoft XPS Document Writer v4` on Windows 10/11.
- Moves job receipt, persistence, retry, rendering, and USB transport into the
  automatic delayed-start `CanonLbp1120Service` Windows service.
- Keeps pending jobs in `%ProgramData%\Canon LBP-1120 Bridge\Jobs`, so they are
  independent of user login and the old startup tray process.
- Native 600 x 600 dpi output with no 2x2/4x4 detail-reduction fallback.
- Direct XPS path renders one page at a time in memory and sends every document
  page through one CAPT/USB session, without intermediate PNG page files.
- Transport behavior is verified against 11 Windows XP Canon-driver USBPcap
  captures supplied from the physical LBP-1120.
- CAPT raster records use the original driver's approximately 32 KiB profile
  instead of artificially splitting dense Word/PDF pages into hundreds of records.
- A job succeeds only after the printer's completed-page counter reaches the
  document page count and the printer acknowledges CAPT `JOB_END`.
- Dynamic-programming old-SCoA encoder based on commands verified against Canon's
  original Linux `captfilter`.
- Every encoded page is decoded and compared with all 6968 source raster rows
  before it can be sent to USB.
- The built-in regression test verifies all four fitted source edges and the
  final row of the physical printable area.
- USB streaming services the CAPT engine before every raster packet, relies on
  actual write backpressure, and avoids both the 75-packet stall and false
  engine-busy truncation.
- Offline jobs retry automatically; a failed document is retried as one complete
  CAPT job so a transport interruption cannot silently skip a page.
- Each Windows job has an atomically persisted state journal and a durable
  completion receipt committed before queue deletion, preventing duplicate output
  after a deletion or service-restart failure.
- Control Center is intentionally minimal: print test page, check CAPT status,
  open the system queue, restart print services, create a diagnostic ZIP, run
  offline stress tests, and open the service log.
- Windows Application Event Log diagnostics distinguish queue, USB, paper, and
  CAPT failures. Diagnostic ZIPs are anonymized by default.
- Completed and quarantined job history is persisted for diagnostics. Corrupt
  XPS jobs stop blocking the queue after the configured retry count.
- A shipped offline stress suite covers multi-page XPS and corrupt-input rejection.
- Repair restores the system queue, A4/600 dpi profile, local spool port, and
  Windows service without deleting correctly saved print jobs.
- Updates wait for previous bridge processes to release installed files and
  retry transiently locked copies instead of failing halfway through.
- Queue profile is A4, portrait, 600 x 600 dpi; the CAPT bridge always produces
  monochrome output.

The LBP-1120 physical raster area is approximately `200.5 x 286.9 mm`, smaller
than full A4. A complete A4 page must therefore be geometrically fitted into that
area to avoid clipping. Rasterization and SCoA encoding remain lossless at 600 dpi.

## Install

Download the latest `Setup-Canon-LBP1120.exe` from GitHub Releases and run it
as administrator.

If you build from source, run:

```text
powershell -ExecutionPolicy Bypass -File .\build-release.ps1
outputs\Setup-Canon-LBP1120.exe
```

Windows 10/11 x64 is the supported target. XPS Services must be enabled; Setup
tries to enable them automatically before creating the queue.

After UAC confirmation, print from Word, a PDF viewer, a browser, or another
application by selecting `Canon LASER SHOT LBP-1120`.

## Build And Verify

```powershell
powershell -ExecutionPolicy Bypass -File .\build-release.ps1
.\outputs\CanonLbp1120Bridge.exe selftest
.\outputs\CanonLbp1120Bridge.exe devices
powershell -ExecutionPolicy Bypass -File .\Diagnose-Canon1120.ps1
powershell -ExecutionPolicy Bypass -File .\Test-CanonLbp1120-Installation.ps1
```

Visual Studio and the WDK are not required. The build uses the .NET Framework
compiler included with Windows PowerShell.

To build an Authenticode-signed release after importing a trusted code-signing
certificate:

```powershell
powershell -ExecutionPolicy Bypass -File .\Sign-Release.ps1 `
  -CertificateThumbprint 'CERTIFICATE_THUMBPRINT'
```

See `SIGNING.md` and `XP-USB-CAPTURE-FINDINGS.md`.

## Limitations

- The physical USB device uses Microsoft's signed inbox `usbprint.sys`. The
  community CAPT renderer/transport and installer are user-mode components and
  require an Authenticode code-signing certificate for trusted distribution.
- It supports LASER SHOT LBP-1120 only, not i-SENSYS LBP112 or imageCLASS D1120.
- USB is supported; the parallel port is not.
- Final physical verification requires a connected printer.

## Sources And License

- <https://github.com/andgineer/lbp-1120-cups>
- <https://github.com/aformusatii/capt-0.1>
- <https://github.com/roginvs/canon-capt>
- <https://github.com/agalakhov/captdriver>
- <https://github.com/caxapyk/capt_lbp810-1120>

The project is distributed under GPL-2.0-or-later. See `COPYING`.
