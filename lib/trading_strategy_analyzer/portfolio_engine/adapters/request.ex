defmodule TradingStrategyAnalyzer.PortfolioEngine.Adapters.Request do
  @moduledoc """
  Punto de entrada único del motor.

  Acepta un mapa Elixir o un string JSON y delega en los adaptadores de
  portafolio, política, mercado y estrategias. El resultado es un contexto
  normalizado que el núcleo puede interpretar sin conocer el origen de los
  datos.

  Orden del flujo de adaptación:

      request
        ├── Portfolio.load   -> portafolio + valuación + pesos actuales
        ├── Policy.load      -> política validada
        ├── Market.load      -> contexto de mercado por activo
        └── Strategy.load    -> perfiles de estrategia con evidencia
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Adapters.{
    Helpers,
    Market,
    Policy,
    Portfolio,
    Strategy
  }

  alias TradingStrategyAnalyzer.PortfolioEngine.Support.Money

  def prepare(request, opts \\ []) do
    with {:ok, request} <- normalize_request(request),
         {:ok, as_of} <- resolve_as_of(request, opts),
         {:ok, portfolio, valuation, current_strategy_weights} <-
           Portfolio.load(Helpers.get(request, :portfolio)),
         {:ok, policy} <-
           Policy.load(
             portfolio,
             Helpers.get(request, :policy),
             Helpers.get(request, :risk_profile)
           ),
         {:ok, market} <-
           Market.load(
             Helpers.get(request, :markets),
             Helpers.get(request, :strategies, []),
             policy,
             as_of
           ),
         {:ok, profiles} <-
           Strategy.load(Helpers.get(request, :strategies, []), market, policy),
         {:ok, prices} <-
           build_prices(valuation, market, Helpers.get(request, :prices)) do
      {:ok,
       %{
         request: request,
         as_of: as_of,
         portfolio: portfolio,
         valuation: valuation,
         current_strategy_weights: current_strategy_weights,
         policy: policy,
         market: market,
         profiles: profiles,
         prices: prices,
         periods_per_year:
           Helpers.get(request, :periods_per_year) ||
             get_in_options(request, :periods_per_year) ||
             252
       }}
    end
  end

  defp normalize_request(request) when is_map(request), do: {:ok, request}

  defp normalize_request(request) when is_binary(request) do
    case Jason.decode(request) do
      {:ok, decoded} when is_map(decoded) -> {:ok, decoded}
      _ -> {:error, :invalid_json_request}
    end
  end

  defp normalize_request(_request), do: {:error, :request_must_be_a_map_or_json_string}

  defp resolve_as_of(request, opts) do
    value =
      Keyword.get(opts, :as_of) ||
        Helpers.get(request, :as_of) ||
        DateTime.utc_now() |> DateTime.truncate(:second)

    Helpers.datetime(value, :as_of)
  end

  defp get_in_options(request, key) do
    case Helpers.get(request, :options) do
      %{} = options -> Helpers.get(options, key)
      _ -> nil
    end
  end

  defp build_prices(valuation, market, raw_prices) do
    from_portfolio =
      Map.new(valuation.rows, fn row ->
        {row.asset_id,
         %{
           price: row.price,
           symbol: row.symbol,
           name: row.name
         }}
      end)

    from_market =
      Map.new(market, fn {asset_id, info} ->
        {asset_id,
         %{
           price: info.price,
           symbol: info.symbol,
           name: info.name
         }}
      end)

    base =
      Map.merge(from_market, from_portfolio, fn _asset_id, market_info, portfolio_info ->
        %{
          price: portfolio_info.price || market_info.price,
          symbol: portfolio_info.symbol || market_info.symbol,
          name: portfolio_info.name || market_info.name
        }
      end)

    with {:ok, explicit} <- normalize_prices(raw_prices) do
      prices =
        Map.merge(base, explicit, fn _asset_id, old, new ->
          %{
            price: new.price || old.price,
            symbol: new.symbol || old.symbol,
            name: new.name || old.name
          }
        end)

      {:ok, prices}
    end
  end

  defp normalize_prices(nil), do: {:ok, %{}}

  defp normalize_prices(prices) when is_map(prices) do
    Enum.reduce_while(prices, {:ok, %{}}, fn {asset_id, value}, {:ok, acc} ->
      {price_value, symbol, name} =
        if is_map(value) do
          {
            Helpers.get(value, :price),
            Helpers.get(value, :symbol),
            Helpers.get(value, :name)
          }
        else
          {value, nil, nil}
        end

      case Helpers.decimal_or_nil(price_value, {:price, asset_id}) do
        {:ok, price} ->
          entry = %{price: price, symbol: symbol, name: name}
          {:cont, {:ok, Map.put(acc, Helpers.id(asset_id), entry)}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
  end

  defp normalize_prices(_), do: {:error, :prices_must_be_a_map}

  @doc "Convierte precios externos a `Decimal` sin lanzar."
  def normalize_price(value) do
    case Money.parse(value) do
      {:ok, decimal} -> decimal
      _ -> nil
    end
  end
end
