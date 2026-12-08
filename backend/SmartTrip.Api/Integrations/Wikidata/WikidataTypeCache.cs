using SmartTrip.Api.Features.PlaceEnrichment;

namespace SmartTrip.Api.Integrations.Wikidata;

public sealed class WikidataTypeCache
{
    private readonly object sync = new();
    private readonly Dictionary<string, WikidataTypeEvidence> nodes = [];

    public WikidataTypeEvidence? Find(string qid, DateTimeOffset now)
    {
        lock (sync)
        {
            return nodes.TryGetValue(qid, out var value) && value.RetrievedAt.AddDays(1) > now ? value : null;
        }
    }

    public void Store(WikidataTypeEvidence node)
    {
        lock (sync)
        {
            if (nodes.Count >= 512)
            {
                nodes.Remove(nodes.MinBy(x => x.Value.RetrievedAt).Key);
            }
            nodes[node.Qid] = node;
        }
    }
}
