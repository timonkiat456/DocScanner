# Doc Scanner (Android)

Scan documents, add pages, reorder, save/share as PDF.

## Build the APK with GitHub (no computer tools needed)
1. Create a new GitHub repository.
2. Upload ALL files from this folder, keeping the structure:
   `lib/main.dart`, `pubspec.yaml`, `.github/workflows/build.yml`.
   (If the hidden `.github` folder doesn't upload: "Add file > Create new file",
   type `.github/workflows/build.yml` as the name, and paste the file contents.)
3. Open the **Actions** tab > **Build Android APK** > **Run workflow**.
4. Wait about 5-10 minutes. Open the finished run, download **doc-scanner-apk** (a zip).
5. Unzip, send `app-release.apk` to your phone, tap it, allow "install unknown apps".

If the build fails, open the failed run, copy the red error text, and paste it to Claude.
