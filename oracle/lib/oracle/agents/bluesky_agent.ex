defmodule Oracle.Agents.BlueskyAgent do
  use Oracle.Agents.Base

  @api_url "https://api.bsky.app/xrpc/app.bsky.feed.searchPosts"

  def start_link(opts) do
    category = Keyword.fetch!(opts, :category)
    name = {:via, Registry, {Oracle.AgentRegistry, {__MODULE__, category}}}
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @impl Oracle.Engine.PollingAgent
  def fetch(%{category: category} = _state) do
    params = %{
      "q" => query_for_category(category),
      "limit" => "25",
      "sort" => "latest"
    }

    IO.puts("Hitting Bluesky search")

    case Oracle.HTTP.get(@api_url, params: params) do
      {:ok, %{"posts" => posts}} -> parse_response(posts)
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
    :timer.minutes(10)
  end

  defp parse_response(posts) do
    signals =
      posts
      |> Enum.filter(fn post -> get_in(post, ["record", "text"]) end)
      |> Enum.map(fn post ->
        text = get_in(post, ["record", "text"])
        handle = get_in(post, ["author", "handle"]) || "unknown"
        rkey = post["uri"] |> String.split("/") |> List.last()
        url = "https://bsky.app/profile/#{handle}/post/#{rkey}"

        %{
          source: :bluesky,
          source_url: url,
          title: String.slice(text, 0, 100),
          content: text
        }
      end)

    {:ok, signals}
  end

  defp query_for_category(:finance), do: "economy stocks inflation"
  defp query_for_category(:politics), do: "election congress legislation"
  defp query_for_category(:crypto), do: "bitcoin crypto ethereum"
  defp query_for_category(:sports), do: "NBA NFL MLB sports"
  defp query_for_category(:science), do: "research science medicine"
  defp query_for_category(:tech), do: "AI software technology"
end
