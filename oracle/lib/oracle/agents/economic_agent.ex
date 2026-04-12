defmodule Oracle.Agents.EconomicAgent do
  use Oracle.Agents.Base
  require Logger

  @api_url "https://api.stlouisfed.org/fred/series/observations"

  @series %{
    "FEDFUNDS" => "Federal Funds Rate",
    "CPIAUCSL" => "Consumer Price Index",
    "UNRATE" => "Unemployment Rate",
    "GDP" => "Gross Domestic Product",
    "DGS10" => "10-Year Treasury Yield",
    "DEXUSEU" => "USD/EUR Exchange Rate"
  }

  @impl true
  def init(opts) do
    state = opts |> Map.new() |> Map.put(:last_values, %{})
    send(self(), :poll)
    {:ok, state}
  end

  @impl true
  def handle_info(:poll, state) do
    {:ok, all_signals} = fetch(state)
    {changed, new_last_values} = detect_changes(all_signals, state.last_values)

    if changed != [] do
      Logger.info("EconomicAgent: #{length(changed)} series changed")
      process_signals(changed)
    end

    schedule_work(poll_interval())
    {:noreply, %{state | last_values: new_last_values}}
  end

  @impl Oracle.Engine.PollingAgent
  def fetch(_state) do
    api_key = Application.fetch_env!(:oracle, :fred_api_key)

    signals =
      @series
      |> Enum.reduce([], fn {series_id, label}, acc ->
        params = %{
          "series_id" => series_id,
          "api_key" => api_key,
          "sort_order" => "desc",
          "limit" => "1",
          "file_type" => "json"
        }

        case Oracle.HTTP.get(@api_url, params: params) do
          {:ok, %{"observations" => [obs | _]}} ->
            value = obs["value"]

            if value != "." do
              signal = %{
                source: :economic,
                source_url: "https://fred.stlouisfed.org/series/#{series_id}",
                title: "#{label}: #{value} (#{series_id})",
                content: "#{label} (#{series_id}) latest value: #{value}",
                _series_id: series_id,
                _value: value
              }

              [signal | acc]
            else
              acc
            end

          {:ok, _} ->
            acc

          {:error, reason} ->
            Logger.warning("FRED fetch failed for #{series_id}: #{inspect(reason)}")
            acc
        end
      end)

    {:ok, signals}
  end

  @impl Oracle.Engine.PollingAgent
  def relevance_context(signal) do
    signal.content
  end

  @impl Oracle.Engine.PollingAgent
  def poll_interval do
    :timer.minutes(60)
  end

  defp detect_changes(signals, last_values) do
    new_last_values =
      Map.new(signals, fn s -> {s._series_id, s._value} end)

    changed =
      Enum.filter(signals, fn s ->
        Map.get(last_values, s._series_id) != s._value
      end)

    {changed, Map.merge(last_values, new_last_values)}
  end

end
