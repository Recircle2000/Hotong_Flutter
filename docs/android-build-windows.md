# Windows에서 Android 릴리스 빌드 맞추기

업로드 키가 있는 Windows 데스크탑에서 AAB를 만들기 위한 순서입니다. (2026-12-19 기준)

## 맞춰야 하는 버전

| 항목 | 버전 | 맞추는 방법 |
|---|---|---|
| Flutter | 3.50.3 (stable) | 직접 설치 |
| JDK | 21 (Android Studio 내장) | 직접 확인 |
| Android SDK Platform / Build-Tools | 36 / 36.0.0 | SDK Manager |
| NDK | 28.2.13676358 | SDK Manager (없으면 빌드 중 설치 시도) |
| Gradle | 9.5.0 | git pull 하면 자동 |
| Android Gradle Plugin | 9.3.1 | git pull 하면 자동 |
| Kotlin | 2.4.20 | git pull 하면 자동 |
| google-services | 4.6.0 | git pull 하면 자동 |

Android Studio가 Gradle/AGP 업그레이드를 제안해도 수락하지 마세요. 버전은 저장소 값을 그대로 씁니다.

## 1. 코드 받기

업그레이드는 `chore/android-build-tools` 브랜치에 있습니다. 이 브랜치가 원격에 푸시된 뒤에 받을 수 있습니다.

```powershell
git fetch origin
git switch chore/android-build-tools
```

`develop`에 병합한 뒤라면 `git switch develop` 후 `git pull`을 하면 됩니다.

## 2. Flutter와 Android SDK

```powershell
flutter upgrade
flutter --version
```

3.50.3보다 새 버전이 설치되면 Flutter SDK 폴더에서 `git checkout 3.50.3` 후 `flutter --version`을 다시 실행합니다.

Android Studio → SDK Manager에서 설치:

- SDK Platforms: Android 16 (API 36)
- SDK Tools: Android SDK Build-Tools 36.0.0, NDK 28.2.13676358 ("Show Package Details"를 켜면 버전 선택 가능), Command-line Tools

```powershell
flutter doctor -v
```

`Java version`이 21 미만이면 Android Studio 내장 JDK를 지정합니다.

```powershell
flutter config --jdk-dir "C:\Program Files\Android\Android Studio\jbr"
```

## 3. git에 없는 파일 확인

| 파일 | 내용 |
|---|---|
| `assets\.env` | 앱 환경 변수 |
| `android\app\google-services.json` | Firebase 설정 |
| `android\key.properties` | 서명 비밀번호와 키 별칭 |
| 업로드 키 (`.jks`) | `key.properties`의 `storeFile` 위치 |

`storeFile`의 상대 경로는 `android\app\` 기준입니다. 경로에 `\`를 쓰지 말고 `/`를 씁니다.

## 4. 빌드

`--build-number`(versionCode)는 Play Console에 올라간 가장 큰 값보다 커야 합니다. GitHub Actions는 `100 + 실행 번호`를 쓰므로, 손으로 큰 번호를 올리면 이후 CI 업로드가 거절될 수 있습니다. `<번호>`는 Play Console에서 확인한 최댓값 + 1로 바꾸세요.

```powershell
flutter clean
flutter pub get
flutter build appbundle --release --build-number=<번호>
```

결과물: `build\app\outputs\bundle\release\app-release.aab`

## 5. 서명 확인

서명 정보가 하나라도 빠지면 **오류 없이 서명 안 된 번들**이 만들어집니다. 업로드 전에 확인하세요.

```powershell
& "C:\Program Files\Android\Android Studio\jbr\bin\jarsigner.exe" -verify build\app\outputs\bundle\release\app-release.aab
```

`jar verified.`가 나와야 합니다.

## 참고

- Mac에서는 Flutter 3.47.1로만 빌드를 확인했고, 기기 실행은 아직 확인하지 않았습니다.
- JDK 17에서는 AGP 9.3.1의 릴리스 lint가 `removeLast()` 오류로 멈춥니다.
- 내부 테스트에 올린 뒤 앱 실행, 지도, 알림, 토스트를 확인하세요.
- "migrate to Built-in Kotlin" 경고는 지금 빌드에는 영향이 없습니다.
- GitHub Actions에도 서명 키가 Secrets로 등록돼 있어, `develop`에 푸시하면 Windows 없이도 서명·업로드가 됩니다.
