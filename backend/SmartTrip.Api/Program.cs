#region

using SmartTrip.Api;

#endregion

await SmartTripHost.Build(new WebApplicationOptions
{
    Args = args,
}).RunAsync();
