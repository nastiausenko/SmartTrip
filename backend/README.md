# Локальний запуск SmartTrip API

Потрібен .NET 10 SDK. Виконуйте команди з кореня репозиторію.

## User Secrets

Ідентифікатор User Secrets уже налаштовано в проєкті. Згенеруйте локальний токен:

```sh
dotnet user-secrets set --project backend/SmartTrip.Api "DevAccess:Token" "$(openssl rand -hex 32)"
```

Команда зберігає токен у профілі розробника поза Git. User Secrets підходять для розробки, їхні значення зберігаються без шифрування. `/healthz` доступний без токена. Для захищених маршрутів локальний Bearer діє лише в Development через loopback.

## Запуск

**Rider.** Відкрийте `backend/SmartTrip.sln`, виберіть профіль **SmartTrip Local** для `SmartTrip.Api` і натисніть **Run**. Для зупинки натисніть **Stop**. [Профілі запуску Rider](https://www.jetbrains.com/help/rider/Running_LaunchSettings.html)

**CLI.** Запустіть сервер і залиште термінал відкритим. Для зупинки натисніть **Ctrl+C**.

```sh
dotnet run --project backend/SmartTrip.Api --launch-profile "SmartTrip Local"
```

В іншому терміналі перевірте відповідь. Очікується HTTP 200 і тіло `Healthy`.

```sh
curl -i --fail http://127.0.0.1:5080/healthz
```

## Збірка та перевірки

```sh
dotnet build backend/SmartTrip.sln
dotnet run --project backend/SmartTrip.Api.Tests
```

Інтеграційні перевірки запускають Kestrel на тимчасових loopback-портах, тому не конфліктують із локальним сервером. Запускайте їх без приєднаного налагоджувача, щоб перевірити таймаут.

## Конфігурація інфраструктури

Параметри в `SmartTrip.Api/appsettings.json` перевіряються під час запуску. Їх можна перевизначати стандартними змінними середовища .NET, наприклад `Server__RequestTimeoutSeconds=30`.

| Параметр | Початкове значення |
| --- | --- |
| `Server:DevelopmentPort` | 5080, лише loopback у Development |
| `Server:MaxRequestBodyBytes` | 32768 |
| `Server:RequestTimeoutSeconds` | 25 |
| `Server:RequestsPerMinute` | 5 |
| `Server:MaxConcurrentRequests` | 2, без черги |

Ліміти застосовуються до автентифікованих захищених маршрутів. На цьому етапі застосунок має лише відкритий health endpoint. Перевірки створюють свої захищені маршрути виключно в тестовому процесі.

У Production development-токен не дає доступу. Журнал запитів містить код статусу та тривалість, а помилки повертають Problem Details із `code` і `traceId`. Таймаут передає скасування через `RequestAborted`, яке мають враховувати обробники запитів.

`SmartTrip.Api.Tests` — виконуваний інтеграційний набір перевірок без додаткових NuGet-залежностей. Він запускається через `dotnet run` і повертає ненульовий код завершення при помилці. `dotnet test` його не виконує.
