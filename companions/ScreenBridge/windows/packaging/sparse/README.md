# Optional sparse package for Windows notification access

The portable `ScreenBridge.exe` remains the default. Windows notification listening needs both package identity and the `userNotificationListener` capability; the portable build cannot provide either. This template adds identity using an MSIX package with external location, without moving the executable into the package.

## Before using this template

- Use a trusted signing certificate issued for distribution. Its certificate `Subject` must exactly match the `Publisher` values in `Package.appxmanifest` and `app.identity.manifest`. Replace the placeholder in both files consistently.
- Keep the certificate and private key out of source control. This repository contains no signing certificate, trusted publisher identity, installer registration, or user-permission changes.
- A self-signed certificate is only appropriate for local development after the user explicitly trusts its public certificate. It is not a distribution certificate.
- This template requests access to notification titles and content. Windows still requires each user to grant notification access in its own settings. Do not enable notification collection without consent.

## Build and package (opt-in only)

Run these steps on a Windows machine with the .NET 10 SDK and Windows SDK packaging tools. Replace the publisher placeholder first. Do not use `app.identity.manifest` for the normal portable build.

1. Build the executable with the matching embedded identity manifest:

   ```powershell
   dotnet publish .\ScreenBridge.csproj -c Release -r win-x64 --self-contained false -p:ApplicationManifest=app.identity.manifest -o .\artifacts\sparse\app
   ```

   The `msix` element in `app.identity.manifest` must match package `Name`, `Publisher`, and application `Id`. The executable's external-location directory must remain the same after registration.

2. Create a temporary package-input directory containing `Package.appxmanifest` renamed to `AppxManifest.xml`. Copy the app's `logo-128.png` next to `ScreenBridge.exe` in the external-location install directory; the manifest references that file for package visuals. Pack the identity-only MSIX from the manifest directory:

   ```powershell
   MakeAppx.exe pack /o /d .\artifacts\sparse\manifest /nv /p .\artifacts\sparse\ScreenBridge.identity.msix
   ```

3. Sign the MSIX using the trusted certificate through your organization's protected signing process. Do not put certificate passwords in source, scripts, or command history. `MakeAppx` and signing are Windows SDK operations and are not run by the portable build.

4. Only after a signed package and an installer/uninstaller path have been reviewed, register it for the installing user, pointing `-ExternalLocation` at the exact directory containing `ScreenBridge.exe` and `logo-128.png`:

   ```powershell
   Add-AppxPackage -Path .\artifacts\sparse\ScreenBridge.identity.msix -ExternalLocation "<absolute ScreenBridge install directory>"
   ```

   Registration and user permission are separate: Windows asks the user to allow access. Uninstall must unregister the sparse package as well. This is per-user registration; a machine-wide install needs a separately reviewed provisioning/uninstall plan.

## Not performed by this repository change

No certificate was generated, imported, or trusted. No MSIX was packed or signed, no package was registered, no notification permission was requested, and no default project manifest or portable build behavior was changed. The template requires Windows SDK validation and testing on Windows before distribution.

References: [Microsoft sparse package guidance](https://learn.microsoft.com/en-us/windows/apps/desktop/modernize/grant-identity-to-nonpackaged-apps) and [notification listener capability and consent](https://learn.microsoft.com/en-us/windows/apps/develop/notifications/app-notifications/notification-listener).
