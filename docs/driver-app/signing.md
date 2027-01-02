# Signing the Android app (Play App Signing)

Google Play keeps the real **app signing key**. HomeDesk keeps only an **upload key**, which proves an
upload comes from you. If the upload key is ever lost or leaked, Google can reset it; the app itself is
safe. The upload key is never put in git, chat, email or logs (DL-4211).

## 1. Make the upload key (once, on your Mac)

Claude can make it for you on your Mac (it asks to use one folder). To do it yourself instead:

1. Install Java if `keytool -help` in Terminal says "command not found": download "Temurin 21 (LTS)"
   for macOS from adoptium.net and install it.
2. In Terminal, run (one line):
   `keytool -genkeypair -v -keystore homedesk-upload.jks -alias homedesk-upload -keyalg RSA -keysize 4096 -validity 10000`
3. It asks for a password twice (make a long one and save it in your password manager), then your name
   and company. It creates `homedesk-upload.jks` in the folder you are in.

## 2. Keep it safe

- Put `homedesk-upload.jks` and its password in your password manager (1Password, Bitwarden, iCloud
  Keychain notes) and one offline copy (a USB drive kept at the office).
- Never email it, never put it in Google Drive shared folders, never paste the password in chat.

## 3. Give it to GitHub (so it can build the release)

On github.com open the repository `lightblueitsolutions/homedesk` > Settings > Secrets and variables >
Actions > New repository secret, and add four secrets:

| Name                               | Value                                                                                       |
| ---------------------------------- | ------------------------------------------------------------------------------------------- |
| `ANDROID_UPLOAD_KEYSTORE_B64`      | the key file as text: in Terminal run `base64 -i homedesk-upload.jks \| pbcopy`, then paste |
| `ANDROID_UPLOAD_KEYSTORE_PASSWORD` | the password                                                                                |
| `ANDROID_UPLOAD_KEY_ALIAS`         | `homedesk-upload`                                                                           |
| `ANDROID_UPLOAD_KEY_PASSWORD`      | the same password                                                                           |

## 4. Build

GitHub > Actions > "Android driver app" > Run workflow (choose the branch, keep the address). After about
10 minutes the run shows two downloads:

- `homedesk-driver-test-apk`: a test APK (debug-signed) to install on your phone.
- `homedesk-driver-release-<number>`: `app-release.apk` (signed with the upload key, also installable)
  and `app-release.aab` (the file for Google Play).

To install an APK on your phone: send it to the phone, open it, allow "Install unknown apps" for the app
you opened it from, and install.

## 5. Enrol in Play App Signing (first upload)

1. Play Console > Create app ("HomeDesk Driver", App, Free).
2. Testing > Internal testing > Create new release. Play offers "Play App Signing": keep "Use a
   Google-generated key" (recommended) and continue.
3. Upload `app-release.aab`. Google records your upload key from it. From now on every upload must be
   signed with this same upload key.
4. Each new upload needs a higher version code: the workflow uses the run number, so just run it again.
