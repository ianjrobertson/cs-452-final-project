defmodule Oracle.Agents.CongressAgent do
  use Oracle.Agents.Base

  @api_url "https://api.congress.gov/v3/bill"

  @impl Oracle.Engine.PollingAgent
  def fetch(_state) do
    api_key = Application.fetch_env!(:oracle, :congress_api_key)

    params = %{
      "limit" => "50",
      "offset" => "0",
      "format" => "json",
      "api_key" => api_key
    }

    case Oracle.HTTP.get(@api_url, params: params) do
      {:ok, %{"bills" => bills}} -> parse_response(bills)
      {:ok, _body} -> {:ok, []}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl Oracle.Engine.PollingAgent
  def relevance_context(signal) do
    signal.content
  end

  @impl Oracle.Engine.PollingAgent
  def poll_interval do
    :timer.minutes(30)
  end

  defp parse_response(bills) do
    signals =
      bills
      |> Enum.filter(fn bill -> bill["title"] && bill["title"] != "" end)
      |> Enum.map(fn bill ->
        latest_action = get_in(bill, ["latestAction", "text"]) || ""
        bill_url = bill["url"] || "https://congress.gov"
        title = bill["title"]

        %{
          source: :congress,
          source_url: bill_url,
          title: title,
          content: "#{title} — #{latest_action}"
        }
      end)

    {:ok, signals}
  end
end
