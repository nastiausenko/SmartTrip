#region

using System.Net;
using System.Text.Json;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Features.PlaceEnrichment;
using SmartTrip.Api.Integrations.Wikipedia;

#endregion

internal static class WikidataDestinationChecks
{
    public static async Task RunAsync()
    {
        IOptions<WikimediaOptions> options = Options.Create(new WikimediaOptions
        {
            UserAgent = "SmartTrip.Tests/1.0 (https://example.org/contact)",
        });
        using var gate = new WikimediaRequestGate(options, TimeProvider.System);
        using var cache = new MemoryCache(new MemoryCacheOptions());
        using var handler = new Handler();
        using var http = new HttpClient(handler);
        var client = new WikipediaGeographicClient(http, options, gate, TimeProvider.System,
            NullLogger<WikipediaGeographicClient>.Instance, cache);
        var request = new ResolveRequest(null, "Кіото", "city", "en", new ResolveCoordinate(35.01, 135.76),
            IdentificationLanguage: "uk");
        var result = await client.FindAsync(request, null, default(CancellationToken));
        if (GeographicMatcher.Match(request, result.Entities, result.Truncated).Status != "resolved" ||
            result.Entities.Single().Provider != CatalogProvider.Wikidata || handler.Routes.Count != 3 ||
            handler.Routes.Contains("wikipedia"))
        {
            throw new Exception(
                "Destination must use multilingual Wikidata labels/aliases, city superclass evidence and no Wikipedia lookup");
        }

        var city = result.Entities.Single();
        if (city.CatalogKind != GeoEntityKind.City || city.Facts["P18"].Single() != "City.png" ||
            city.Names.All(x => x.Language != "en"))
        {
            throw new Exception(
                "Destination names, city classification and P18 must come from the same identity response");
        }

        int before = handler.Routes.Count;
        await client.FindAsync(request with
        {
            Language = "uk",
        }, city.Qid, default(CancellationToken));
        if (handler.Routes.Count != before + 1)
        {
            throw new Exception("Known QID skips search and cached superclass evidence skips type lookup");
        }

        if (GeographicMatcher.Match(request with
            {
                Coordinate = new ResolveCoordinate(35.06, 135.76),
            }, [city]).Status != "resolved" ||
            GeographicMatcher.Match(request with
            {
                Coordinate = new ResolveCoordinate(36, 135.76),
            }, [city]).Status != "notFound" ||
            GeographicMatcher.Match(request with
            {
                Kind = "place",
            }, [
                city with
                {
                    CatalogKind = GeoEntityKind.Place, Coordinate = new ResolveCoordinate(35.06, 135.76),
                },
            ]).Status != "notFound" ||
            GeographicMatcher.Match(request, [
                city with
                {
                    CatalogKind = GeoEntityKind.Place,
                },
            ]).Status != "notFound")
        {
            throw new Exception(
                "Cities retain a 10 km radius and require sourced city classification; Places retain 200 m");
        }

        handler.DirectCity = true;
        before = handler.Routes.Count;
        var direct = await client.FindAsync(request with
        {
            Name = "Kyoto", IdentificationLanguage = "en",
        }, null, default(CancellationToken));
        if (direct.Entities.Single().CatalogKind != GeoEntityKind.City || !handler.Routes.Skip(before).SequenceEqual(
            new[]
            {
                "search",
                "entities",
            }))
        {
            throw new Exception("Direct P31 city evidence must not trigger unnecessary superclass requests");
        }

        Console.WriteLine(
            "Destination Wikidata checks passed: language-independent aliases, bounded city superclass lookup/cache, shared P18, no Wikipedia calls and city-specific geography.");
    }

    private sealed class Handler : HttpMessageHandler
    {
        public readonly List<string> Routes = [];
        public bool DirectCity;

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            if (request.RequestUri!.Host != "www.wikidata.org")
            {
                throw new Exception("Destination must not fetch Wikipedia descriptions or search language versions");
            }

            string query = Uri.UnescapeDataString(request.RequestUri.Query);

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

            object response;
            if (query.Contains("list=search"))
            {
                Routes.Add("search");
                if (query.Contains("language=") || !query.Contains("inlabel:"))
                {
                    throw new Exception("Identity search must not depend on display/identification language");
                }

                response = new
                {
                    query = new
                    {
                        search = new[]
                        {
                            new
                            {
                                title = "Q100",
                            },
                        },
                    },
                    @continue = new
                    {
                        sroffset = 5,
                    },
                };
            }
            else if (query.Contains("ids=Q500"))
            {
                Routes.Add("type");
                response = new
                {
                    entities = new Dictionary<string, object>
                    {
                        ["Q500"] = new
                        {
                            claims = new
                            {
                                P279 = new[]
                                {
                                    Statement(new
                                    {
                                        id = "Q515",
                                    }),
                                },
                            },
                        },
                    },
                };
            }
            else
            {
                Routes.Add("entities");
                response = new
                {
                    entities = new Dictionary<string, object>
                    {
                        ["Q100"] = new
                        {
                            lastrevid = 100,
                            labels = new
                            {
                                en = new
                                {
                                    value = "Kyoto",
                                },
                                uk = new
                                {
                                    value = "Кіото",
                                },
                            },
                            aliases = new
                            {
                                ja = new[]
                                {
                                    new
                                    {
                                        value = "京都市",
                                    },
                                },
                            },
                            claims = new
                            {
                                P625 = new[]
                                {
                                    Statement(new
                                    {
                                        latitude = 35.01,
                                        longitude = 135.76,
                                        globe = "http://www.wikidata.org/entity/Q2",
                                    }),
                                },
                                P31 = new[]
                                {
                                    Statement(new
                                    {
                                        id = DirectCity ? "Q515" : "Q500",
                                    }),
                                },
                                P18 = new[]
                                {
                                    Statement("City.png"),
                                },
                            },
                        },
                    },
                };
            }

            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(JsonSerializer.Serialize(response)),
            });
        }
    }
}
