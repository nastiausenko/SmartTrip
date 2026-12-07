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

## Gemini: ключ і конфігурація

Перевірено за офіційною документацією 07.12.2026: початкова модель `gemini-4-hydrogen` є стабільною, підтримує structured outputs і GenerateContent. Інші актуальні моделі — `gemini-4-carbon` та `gemini-4-neon`; доступ конкретного проєкту перевіряйте в AI Studio. Модель змінюється конфігурацією, без змін контракту `ILlmClient`.

Джерела: [моделі](https://aistudio.google.com/docs/models), [Hydrogen](https://aistudio.google.com/docs/models/gemini-4-hydrogen), [GenerateContent для Hydrogen](https://aistudio.google.com/docs/whats-new-gemini-4-hydrogen), [structured outputs](https://aistudio.google.com/docs/structured-output), [REST GenerateContent](https://aistudio.google.com/api-reference/generate-content/generate-content), [API keys](https://aistudio.google.com/docs/api-key).

1. Відкрийте [Google AI Studio → API keys](https://aistudio.google.com/apikey), виберіть або створіть Google Cloud project і створіть ключ. Перевірте доступність моделі, квоти та billing вашого проєкту.
2. Збережіть ключ у вже налаштовані .NET User Secrets. Команда нижче приховує введення і не додає ключ до історії shell:

```sh
python3 -c 'import getpass,json; print(json.dumps({"Ai:ApiKey":getpass.getpass("Gemini API key: ")}))' | dotnet user-secrets set --project backend/SmartTrip.Api
```

Не записуйте ключ у `appsettings.json`, launchSettings, Swift або Git. User Secrets зберігаються поза репозиторієм, без шифрування; у Development вони завантажуються стандартним конфігураційним конвеєром ASP.NET Core. У production використовуйте кероване сховище секретів.

| Параметр | Початкове значення |
| --- | --- |
| `Ai:Model` | `gemini-4-hydrogen` |
| `Ai:ApiKey` | Лише User Secrets; у репозиторії відсутній |
| `Ai:TimeoutSeconds` | 20, спільний дедлайн заголовків і тіла відповіді |
| `Ai:MaxOutputTokens` | 4096, загальна верхня межа; серверний виклик може встановити меншу |

Значення перевіряються під час запуску; відсутність ключа дозволяє працювати `/healthz`, але генерація повертає `llm_not_configured`. Для endpoint залишайте запас між `Ai:TimeoutSeconds` та `Server:RequestTimeoutSeconds` (початково 20/25 секунд).

`ILlmClient.GenerateAsync` приймає серверну інструкцію, серіалізований JSON-контекст, JSON Schema, опційний бюджет токенів і `CancellationToken`; повертає незалежний від провайдера `JsonElement`. Адаптер передає схему через `generationConfig.responseJsonSchema` з `responseMimeType=application/json`, приймає лише завершений `STOP`, відкидає thoughts і перевіряє синтаксис JSON. Розмір відповіді обмежено 1 MiB. Повної локальної реалізації JSON Schema validator немає: Gemini підтримує підмножину JSON Schema, а майбутній сценарій має перевіряти DTO, предметні значення й обмеження, яких провайдер не забезпечує.

Відмови дають `422 llm_refused`; некоректні, порожні, незавершені відповіді та відхилений провайдером запит — `502`; недоступність, відсутня конфігурація та квота провайдера — `503`; таймаут — `504 llm_timeout`. Локальний rate limiter зберігає `429`. Problem Details містить `code` і `traceId`, а відомий `Retry-After` передається без автоматичного повтору. Скасування від caller залишається `OperationCanceledException`. Тіла помилок та оригінальні винятки провайдера не передаються клієнту й не журналюються; логування typed HttpClient вимкнене.

## Ручна перевірка Gemini без нового endpoint

`/healthz` не викликає LLM. Автоматичний набір `dotnet run --project backend/SmartTrip.Api.Tests` використовує лише підставний HTTP handler для Gemini. Для одного реального запиту створіть тимчасову console-програму поза репозиторієм (потенційно тарифікується):

```sh
smarttrip_repo="$PWD"
smarttrip_smoke="$(mktemp -d /tmp/smarttrip-gemini.XXXXXX)"
dotnet new console --framework net10.0 --output "$smarttrip_smoke"
dotnet add "$smarttrip_smoke" reference "$smarttrip_repo/backend/SmartTrip.Api/SmartTrip.Api.csproj"
```

Замініть `Program.cs` у цій тимчасовій папці:

```csharp
using System.Text.Json;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using SmartTrip.Api;
using SmartTrip.Api.Integrations.LLM;

var builder = Host.CreateApplicationBuilder();
builder.Configuration
    .AddJsonFile(Path.Combine(args[0], "backend/SmartTrip.Api/appsettings.json"))
    .AddUserSecrets(typeof(SmartTripHost).Assembly, optional: false);
builder.Services.AddLlmClient();
using var host = builder.Build();
using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(30));
var result = await host.Services.GetRequiredService<ILlmClient>().GenerateAsync(new LlmRequest
{
    SystemInstruction = "Return a JSON object with ok set to true. Synthetic integration check only.",
    Context = JsonSerializer.SerializeToElement(new { input = "synthetic check" }),
    ResponseSchema = JsonSerializer.SerializeToElement(new
    {
        type = "object", properties = new { ok = new { type = "boolean" } }, required = new[] { "ok" }
    })
}, deadline.Token);
if (!result.GetProperty("ok").GetBoolean()) throw new Exception("Unexpected smoke result.");
Console.WriteLine("Gemini smoke check passed.");
```

Запустіть `dotnet run --project "$smarttrip_smoke" -- "$smarttrip_repo"`. Очікується `Gemini smoke check passed.`; промпт, ключ і повна відповідь не виводяться. Це перевіряє справжні DI, User Secrets, typed HttpClient та structured output, не додаючи маршрутів або сценаріїв до API. Для локальної перевірки скасування тимчасово скоротіть caller-дедлайн у цьому прикладі; не використовуйте реальні дані подорожей.
