#region

using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Features.PlaceEnrichment;
using SmartTrip.Api.Integrations.Wikipedia;

#endregion

internal static class WikidataPlaceChecks
{
    public static async Task RunAsync()
    {
        foreach (string language in new[]
            {
                "en",
                "uk",
            })
        {
            using var fixture = new Fixture();
            var request = Request(language);
            var result = await fixture.Client.FindAsync(request, null, default(CancellationToken));
            (string Status, GeographicEntitySnapshot[] Candidates) match =
                GeographicMatcher.Match(request, result.Entities, result.Truncated);
            Require(match.Status == "resolved" && match.Candidates.Single().Qid == "Q100",
                "Name/coordinates must win over first search rank");
            var entity = match.Candidates[0];
            Require(entity.Names.Any(x => x.Value == "Тауер") && entity.Metadata?.Language == language,
                "Aliases and display language are independent");
            Require(entity.Facts["P18"].Single() == "Tower.jpg",
                "Reuse P18 fetched with identity, without a duplicate claims request");
            Require(fixture.Handler.Routes.SequenceEqual(new[]
            {
                "search",
                "entities",
                "description",
            }), "Cold request uses exactly three HTTP calls");
            var known = entity with
            {
                CatalogId = Guid.NewGuid(), ExpiresAt = DateTimeOffset.UtcNow.AddDays(1),
            };
            var store = new Catalog(known);
            var resolver = new GeographicResolver(store, fixture.Client, TimeProvider.System);
            var cached = await resolver.ResolveAsync(request, default(CancellationToken));
            Require(cached.Status == "resolved" && fixture.Handler.Routes.Count == 3,
                "Catalog hit uses zero HTTP calls");
            store.Entity = known with
            {
                Metadata = null,
            };
            await resolver.ResolveAsync(request, default(CancellationToken));
            Require(fixture.Handler.Routes.Count == 4 && fixture.Handler.Routes.Last() == "description",
                "Missing description reuses identity and sitelink");
        }

        using (var fixture = new Fixture())
        {
            var request = Request("en");
            var known = await fixture.Client.FindAsync(request, "Q100", default(CancellationToken));
            Require(fixture.Handler.Routes.SequenceEqual(new[]
            {
                "entities",
                "description",
            }) && known.Entities.Length == 1, "Known QID skips search");
        }

        using (var fixture = new Fixture())
        {
            var request = Request("en") with
            {
                CountryCode = "GB",
            };
            var found = await fixture.Client.FindAsync(request, null, default(CancellationToken));
            Require(
                GeographicMatcher.Match(request, found.Entities, found.Truncated).Status == "resolved" &&
                found.Entities.Single(x => x.Qid == "Q100").CountryCode == "GB",
                "Country must be independently verified through P17/P297 in the same batch");
            Require(fixture.Handler.Routes.Count == 3, "Country validation stays within the cold budget");
        }

        using (var fixture = new Fixture())
        {
            var request = Request("en") with
            {
                CountryCode = "FR",
            };
            var found = await fixture.Client.FindAsync(request, null, default(CancellationToken));
            Require(
                GeographicMatcher.Match(request, found.Entities, found.Truncated).Status == "notFound" &&
                fixture.Handler.Routes.Count == 2, "Wrong country is rejected without loading a description");
        }

        using (var fixture = new Fixture())
        {
            var request = Request("en") with
            {
                CountryCode = "GB",
            };
            var found = await fixture.Client.FindAsync(request, "Q100", default(CancellationToken));
            Require(GeographicMatcher.Match(request, found.Entities, found.Truncated).Status == "resolved" &&
                fixture.Handler.Routes.SequenceEqual(new[]
                {
                    "entities",
                    "country",
                    "description",
                }), "Known QID only fetches missing ISO evidence through one P297 claim request");
        }

        using (var fixture = new Fixture())
        {
            var known = new GeographicEntitySnapshot("Q100", "", [new GeographicName("uk", "Тауер", true)], [], [],
                null, [], [], Request("uk").Coordinate, [], [],
                Guid.NewGuid(), GeoEntityKind.Place, RetrievedAt: DateTimeOffset.UtcNow,
                ExpiresAt: DateTimeOffset.UtcNow.AddDays(1), Provider: CatalogProvider.Wikipedia,
                Metadata: new WikipediaMetadata(null, "English text", "en", "https://en.wikipedia.org/wiki/Tower"));
            var catalog = new Catalog(known);
            var resolver = new GeographicResolver(catalog, fixture.Client, TimeProvider.System);
            await resolver.ResolveAsync(Request("uk"), default(CancellationToken));
            Require(fixture.Handler.Routes.SequenceEqual(new[]
                {
                    "entities",
                    "description",
                }) && catalog.Entity.Metadata?.Language == "uk",
                "Legacy profiles reuse QID when only another language is missing");
        }

        using (var fixture = new Fixture())
        {
            fixture.Handler.Ambiguous = true;
            var request = Request("en");
            var found = await fixture.Client.FindAsync(request, null, default(CancellationToken));
            Require(
                GeographicMatcher.Match(request, found.Entities).Candidates.Single().Qid == "Q100" &&
                fixture.Handler.Routes.Count == 3,
                "Equal best matches select deterministically and fetch only one description");
        }

        using (var fixture = new Fixture())
        {
            fixture.Handler.Truncated = true;
            var found = await fixture.Client.FindAsync(Request("en"), null, default(CancellationToken));
            Require(
                found.Truncated &&
                GeographicMatcher.Match(Request("en"), found.Entities, found.Truncated).Status == "resolved" &&
                fixture.Handler.Routes.Count == 3,
                "Search continuation does not block the best geographic match or add requests");
        }

        using (var fixture = new Fixture())
        {
            fixture.Handler.DescriptionUnavailable = true;
            var found = await fixture.Client.FindAsync(Request("en"), null, default(CancellationToken));
            Require(found.Entities.Single(x => x.Qid == "Q100").Metadata is null,
                "Description outage keeps identity without a negative text result");
        }

        using (var fixture = new Fixture())
        {
            fixture.Handler.WrongArticleQid = true;
            var found = await fixture.Client.FindAsync(Request("en"), null, default(CancellationToken));
            Require(found.Entities.Single(x => x.Qid == "Q100").Metadata is null,
                "A redirected unrelated article cannot supply a description");
        }

        using (var fixture = new Fixture())
        {
            fixture.Handler.SearchUnavailable = true;
            try
            {
                await fixture.Client.FindAsync(Request("en"), null, default(CancellationToken));
                throw new Exception("Expected temporary provider failure");
            }
            catch (GeographicProviderUnavailableException error)
            {
                Require(error.RetryAfter == 60, "Respect Retry-After without treating 429 as no candidates");
            }
        }

        Console.WriteLine(
            "Wikidata Place checks passed: 3 cold calls, multilingual aliases, rank-independent coordinates, known QID/catalog reuse, description-only refresh, best match, non-blocking truncation, QID verification and temporary failures. Mock HTTP only.");
    }

    private static ResolveRequest Request(string language)
    {
        return new ResolveRequest(null, "Тауер", "place", language, new ResolveCoordinate(51.5081, -0.0759));
    }

    private static void Require(bool value, string message)
    {
        if (!value)
        {
            throw new Exception(message);
        }
    }

    private sealed class Fixture : IDisposable
    {
        public readonly Handler Handler = new();
        private readonly HttpClient http;
        private readonly WikimediaRequestGate gate;
        public readonly WikipediaGeographicClient Client;

        public Fixture()
        {
            IOptions<WikimediaOptions> options = Options.Create(new WikimediaOptions
            {
                UserAgent = "SmartTrip.Tests/1.0 (https://example.org/contact)",
            });
            gate = new WikimediaRequestGate(options, TimeProvider.System);
            http = new HttpClient(Handler);
            Client = new WikipediaGeographicClient(http, options, gate, TimeProvider.System,
                NullLogger<WikipediaGeographicClient>.Instance);
        }

        public void Dispose()
        {
            http.Dispose();
            gate.Dispose();
        }
    }

    private sealed class Catalog(GeographicEntitySnapshot entity) : IGeographicCatalog
    {
        public GeographicEntitySnapshot Entity = entity;

        public Task<GeographicEntitySnapshot[]> FindAsync(ResolveRequest request, CancellationToken ct)
        {
            return Task.FromResult(new[]
            {
                Entity,
            });
        }

        public Task<Guid> SaveConfirmedAsync(GeographicEntitySnapshot value, GeoEntityKind kind, CancellationToken ct)
        {
            Entity = value;
            return Task.FromResult(value.CatalogId ?? throw new Exception("Expected catalog identity"));
        }
    }

    private sealed class Handler : HttpMessageHandler
    {
        public readonly List<string> Routes = [];
        public bool Ambiguous, Truncated, DescriptionUnavailable, WrongArticleQid, SearchUnavailable;
        private string? country;

        private static HttpResponseMessage Json(object value)
        {
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(JsonSerializer.Serialize(value)),
            };
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            string query = Uri.UnescapeDataString(request.RequestUri!.Query);
            if (request.RequestUri.Host == "www.wikidata.org" && query.Contains("list=search"))
            {
                Routes.Add("search");
                country = query.Contains("P297=GB") ? "GB" : query.Contains("P297=FR") ? "FR" : null;
                Require(
                    query.Contains("inlabel:") && !query.Contains("language=") &&
                    query.Contains(country is null ? "srlimit=5" : "srlimit=6"),
                    "Search must be multilingual and bounded");
                if (SearchUnavailable)
                {
                    var response = new HttpResponseMessage(HttpStatusCode.TooManyRequests);
                    response.Headers.RetryAfter = new RetryConditionHeaderValue(TimeSpan.FromSeconds(60));
                    return Task.FromResult(response);
                }

                List<object> hits = new()
                {
                    new
                    {
                        title = "Q101",
                    },
                    new
                    {
                        title = "Q100",
                    },
                };
                if (country is not null)
                {
                    hits.Add(new
                    {
                        title = country == "GB" ? "Q145" : "Q142",
                    });
                }

                Dictionary<string, object> data = new()
                {
                    ["query"] = new
                    {
                        search = hits,
                    },
                };
                if (Truncated)
                {
                    data["continue"] = new
                    {
                        sroffset = 5,
                    };
                }

                return Task.FromResult(Json(data));
            }

            if (request.RequestUri.Host == "www.wikidata.org" && query.Contains("action=wbgetclaims"))
            {
                Require(query.Contains("property=P297"), "Fetch only the missing country property");
                Routes.Add("country");
                return Task.FromResult(Json(new
                {
                    claims = new
                    {
                        P297 = new[]
                        {
                            new
                            {
                                rank = "normal",
                                mainsnak = new
                                {
                                    snaktype = "value",
                                    datavalue = new
                                    {
                                        value = "GB",
                                    },
                                },
                            },
                        },
                    },
                }));
            }

            string language = query.Contains("ukwiki") || request.RequestUri.Host == "uk.wikipedia.org" ? "uk" : "en";
            if (request.RequestUri.Host == "www.wikidata.org")
            {
                Routes.Add("entities");
                Require(query.Contains("action=wbgetentities") && query.Contains("sitefilter="),
                    "Batch only requested entity sections and localized sitelink");

                object Statement(object value)
                {
                    return new
                    {
                        rank = "normal",
                        mainsnak = new
                        {
                            snaktype = "value",
                            datavalue = new
                            {
                                value,
                            },
                        },
                    };
                }

                object Item(string id, bool near)
                {
                    return new
                    {
                        id,
                        lastrevid = 100,
                        labels = new
                        {
                            en = new
                            {
                                value = "Tower (London)",
                            },
                        },
                        aliases = new
                        {
                            uk = new[]
                            {
                                new
                                {
                                    value = "Тауер",
                                },
                            },
                        },
                        claims = new
                        {
                            P625 = new[]
                            {
                                Statement(new
                                {
                                    latitude = near ? 51.5081 : 0,
                                    longitude = near ? -0.0759 : 0,
                                    globe = "http://www.wikidata.org/entity/Q2",
                                }),
                            },
                            P18 = new[]
                            {
                                Statement("Tower.jpg"),
                            },
                            P17 = new[]
                            {
                                Statement(new
                                {
                                    id = "Q145",
                                }),
                            },
                        },
                        sitelinks = new Dictionary<string, object>
                        {
                            [language + "wiki"] = new
                            {
                                title = "Tower (London)",
                            },
                        },
                    };
                }

                Dictionary<string, object> entities = new()
                {
                    ["Q100"] = Item("Q100", true),
                };
                if (!query.Contains("ids=Q100&"))
                {
                    entities["Q101"] = Item("Q101", Ambiguous);
                }

                if (country is not null)
                {
                    entities[country == "GB" ? "Q145" : "Q142"] = new
                    {
                        claims = new
                        {
                            P297 = new[]
                            {
                                Statement(country),
                            },
                        },
                    };
                }

                return Task.FromResult(Json(new
                {
                    entities,
                }));
            }

            Require(
                request.RequestUri.Host == language + ".wikipedia.org" && query.Contains("titles=") &&
                !query.Contains("search"), "Wikipedia must only load a confirmed QID article");
            Routes.Add("description");
            if (DescriptionUnavailable)
            {
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));
            }

            return Task.FromResult(Json(new
            {
                query = new
                {
                    pages = new[]
                    {
                        new
                        {
                            pageprops = new
                            {
                                wikibase_item = WrongArticleQid ? "Q999" : "Q100",
                            },
                            extract = "Localized text",
                        },
                    },
                },
            }));
        }
    }
}
