# Canon LBP-1120 Bridge 5.2.0

## Highlights

- Windows 10/11 x64 user-mode CAPT bridge for Canon LASER SHOT LBP-1120.
- 600 dpi XPS-to-CAPT rendering with lossless SCoA encoding.
- Windows printer queue integration: print from normal applications by selecting
  `Canon LASER SHOT LBP-1120`.
- Automatic background service with retry, receipt, quarantine, and diagnostics.
- Minimal English Control Center with status cards for the system queue, USB,
  background bridge, and CAPT/jobs.
- One-click actions: print test page, check CAPT status, open system queue,
  restart print services, create diagnostics, run offline stress tests, and open
  the service log.
- English documentation and GitHub-ready source tree.

## Release Assets

Recommended upload assets after running `build-release.ps1`:

- `outputs/Setup-Canon-LBP1120.exe`
- `outputs/Canon-LBP1120-Windows-x64.zip`
- `outputs/Canon-LBP1120-Diagnostics-Tool.zip`

## Notes

The project is GPL-2.0-or-later. It is not an official Canon driver and final
physical print behavior should be verified on a connected LBP-1120.
