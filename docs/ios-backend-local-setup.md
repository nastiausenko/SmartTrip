# Локальне підключення iOS до бекенду

1. Запустіть локальний сервер відповідно до `backend-architecture.md` на `http://127.0.0.1:5080`. iOS Simulator використовує loopback того самого Mac; фізичний iPhone цією адресою до Mac не підключиться.
2. У Xcode відкрийте **Product → Scheme → Manage Schemes**. Створіть копію `SmartTrip`, наприклад `SmartTrip Local`, і вимкніть **Shared**. Приватна схема має зберігатися в `xcuserdata`, який виключено через `.gitignore`. Не додавайте токен до спільної схеми, Build Settings, Info.plist або Swift-файлів.
3. У **Edit Scheme → Run → Info** виберіть **Debug**. У **Arguments → Environment Variables** за потреби задайте:

| Змінна | Значення / призначення |
| --- | --- |
| `SMARTTRIP_BACKEND_BASE_URL` | `http://127.0.0.1:5080` (Debug використовує цю адресу за замовчуванням) |
| `SMARTTRIP_BACKEND_BEARER_TOKEN` | Ваш локальний `DevAccess:Token` із серверного user-secrets; лише значення, без префікса `Bearer ` |
| `SMARTTRIP_BACKEND_HEALTH_CHECK` | `1` для одного запиту `GET /healthz` після запуску застосунку |

Health endpoint не потребує токена: клієнт не надсилає Authorization для цього запиту. Захищені запити за замовчуванням вимагають токен і без нього завершуються до звернення до мережі. Значення токена й тіла відповідей не журналюються. Автоматичних повторів запитів немає.

4. Запустіть застосунок на iOS Simulator. У консолі Xcode очікується `[Backend] GET /healthz: Healthy`. Відповідь читається як UTF-8 текст, а не JSON. Вимкніть `SMARTTRIP_BACKEND_HEALTH_CHECK` після перевірки. Запит не повторюється при повторній появі view; для наступної перевірки перезапустіть застосунок.
5. Зупиніть сервер і перезапустіть застосунок із цим прапорцем. У консолі має бути повідомлення про мережеву помилку; перегляд і редагування локальних подорожей та чеклістів мають працювати. Запит має таймаут 30 секунд, не блокує інтерфейс і скасовується разом із Task.

Debug використовує `Configuration/Debug-Info.plist` із ATS-винятком тільки для `127.0.0.1`, без піддоменів і глобального `NSAllowsArbitraryLoads`. HTTP до інших хостів клієнт відхиляє. Release не підключає цей plist, не читає Debug-змінні середовища й приймає лише HTTPS зі штатною перевіркою сертифіката.

Для майбутньої Release-конфігурації задайте **User-Defined Build Setting** `BACKEND_BASE_URL` для target `SmartTrip`: він потрапляє в `BackendBaseURL` згенерованого Info.plist. Без адреси бекенд недоступний, локальні функції працюють. Release-токен має надходити через інжектований provider після реалізації штатної авторизації; dev-токен у Release не використовується.

Перевірка збірки та ізольованих транспортних тестів (без звернення до сервера):

```sh
xcodebuild -project SmartTrip.xcodeproj -scheme SmartTrip -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project SmartTrip.xcodeproj -scheme SmartTrip -configuration Debug -destination 'platform=iOS Simulator,name=<your simulator>' -only-testing:SmartTripTests/BackendHTTPClientTests test
```
