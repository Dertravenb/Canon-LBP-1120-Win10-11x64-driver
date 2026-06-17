# Signing Canon LBP-1120 Bridge Releases

The printer uses the Windows inbox USB printer-class driver `usbprint.sys`,
which is already signed by Microsoft. No separate kernel driver is installed for
USB access.

To remove warnings for the user-mode components, use a valid Authenticode Code
Signing certificate with a private key. The signing script cannot create a
publicly trusted signature without a trusted certificate.

After importing the certificate into the Windows certificate store, run:

```powershell
powershell -ExecutionPolicy Bypass -File .\Sign-Release.ps1 `
  -CertificateThumbprint 'CERTIFICATE_THUMBPRINT'
```

The script:

1. builds the executables;
2. signs `CanonLbp1120Bridge.exe`, `CanonLbp1120Service.exe`, and Control Center;
3. embeds the signed files into the ZIP and Setup packages;
4. signs the final `Setup-Canon-LBP1120.exe`;
5. verifies all Authenticode signatures.

For public distribution, use a certificate issued by a trusted certificate
authority. A self-signed certificate is suitable only for your own PCs after its
root certificate has been added to Trusted Root Certification Authorities.
