defmodule TradingStrategyAnalyzer.PortfolioEngine.Adapters.Market do
  @moduledoc """
  Adaptador de entrada del contexto de mercado.

  El motor declarativo no calcula indicadores ni consulta velas. Recibe un
  resumen del mercado por activo: tendencia, régimen de volatilidad, RSI,
  volatilidad realizada, antigüedad del dato y, opcionalmente, la tendencia
  histórica por fecha.

  El adaptador acepta dos fuentes equivalentes:

  1. una lista o mapa global `markets`;
  2. un bloque `market` dentro de cada estrategia.

  Si la fecha del último dato no llega explícita, se calcula con `age_days`.
  La frescura se decide comparando esa antigüedad con
  `policy.max_data_age_days`; el motor lógico solo consume el resultado.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Adapters.Helpers
  alias TradingStrategyAnalyzer.PortfolioEngine.Support.Money

  @trends [
    {"bullish", :bullish},
    {"bearish", :bearish},
    {"sideways", :sideways},
    {"unknown", :unknown}
  ]

  @volatilities [
    {"low", :low},
    {"normal", :normal},
    {"high", :high},
    {"extreme", :extreme},
    {"unknown", :unknown}
  ]

  @freshness [
    {"fresh", :fresh},
    {"stale", :stale}
  ]

  def load(raw_markets, raw_strategies, policy, as_of) do
    with {:ok, markets} <- load_global_markets(raw_markets, policy, as_of),
         {:ok, markets} <- load_strategy_markets(markets, raw_strategies, policy, as_of) do
      {:ok, Map.new(markets, fn {asset_id, info} -> {asset_id, info} end)}
    end
  end

  defp load_global_markets(nil, _policy, _as_of), do: {:ok, %{}}

  defp load_global_markets(markets, policy, as_of) when is_map(markets) do
    markets
    |> Enum.map(fn {asset_id, info} ->
      info = if is_map(info), do: Map.put_new(info, "asset_id", asset_id), else: info
      {asset_id, info}
    end)
    |> Enum.reduce_while({:ok, %{}}, fn {asset_id, info}, {:ok, acc} ->
      case normalize_market(info, policy, as_of, asset_id) do
        {:ok, market} -> {:cont, {:ok, Map.put(acc, market.asset_id, market)}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp load_global_markets(markets, policy, as_of) when is_list(markets) do
    Enum.reduce_while(markets, {:ok, %{}}, fn info, {:ok, acc} ->
      case normalize_market(info, policy, as_of, nil) do
        {:ok, market} -> {:cont, {:ok, Map.put(acc, market.asset_id, market)}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp load_global_markets(_markets, _policy, _as_of),
    do: {:error, :markets_must_be_a_list_or_map}

  defp load_strategy_markets(markets, strategies, policy, as_of) when is_list(strategies) do
    Enum.reduce_while(strategies, {:ok, markets}, fn strategy, {:ok, acc} ->
      embedded = Helpers.get(strategy, :market) || Helpers.get(strategy, :market_context)

      if is_map(embedded) do
        default_asset_id =
          Helpers.get(embedded, :asset_id) ||
            Helpers.get(strategy, :primary_asset_id) ||
            get_in_backtest(strategy, :asset_id)

        case normalize_market(embedded, policy, as_of, default_asset_id) do
          {:ok, market} ->
            merged =
              acc
              |> Map.get(market.asset_id, %{})
              |> Map.merge(market)

            {:cont, {:ok, Map.put(acc, market.asset_id, merged)}}

          {:error, reason} ->
            {:halt, {:error, reason}}
        end
      else
        {:cont, {:ok, acc}}
      end
    end)
  end

  defp load_strategy_markets(markets, _strategies, _policy, _as_of), do: {:ok, markets}

  defp get_in_backtest(strategy, key) do
    case Helpers.get(strategy, :backtest) do
      %{} = backtest -> Helpers.get(backtest, key)
      _ -> nil
    end
  end

  defp normalize_market(raw, policy, as_of, default_asset_id) when is_map(raw) do
    asset_id = Helpers.get(raw, :asset_id) || default_asset_id

    with {:ok, asset_id} <- require_asset_id(asset_id),
         {:ok, trend} <- Helpers.strict_enum(Helpers.get(raw, :trend), @trends, :unknown),
         {:ok, volatility} <-
           Helpers.strict_enum(Helpers.get(raw, :volatility), @volatilities, :unknown),
         {:ok, latest_date} <- Helpers.date(Helpers.get(raw, :latest_date), :latest_date),
         {:ok, age_days} <- Helpers.integer(Helpers.get(raw, :age_days), :age_days),
         {:ok, observations} <-
           Helpers.integer(Helpers.get(raw, :observations), :observations),
         {:ok, rsi} <- Helpers.decimal_or_nil(Helpers.get(raw, :rsi), :rsi),
         {:ok, realized_volatility_pct} <-
           Helpers.decimal_or_nil(
             Helpers.get(raw, :realized_volatility_pct),
             :realized_volatility_pct
           ),
         {:ok, trend_strength} <-
           Helpers.decimal_or_nil(Helpers.get(raw, :trend_strength), :trend_strength),
         {:ok, price} <- Helpers.decimal_or_nil(Helpers.get(raw, :price), :price),
         {:ok, trend_by_date} <- normalize_trend_by_date(Helpers.get(raw, :trend_by_date)),
         {:ok, freshness} <-
           resolve_freshness(
             raw,
             Helpers.get(raw, :data_freshness),
             age_days,
             latest_date,
             policy,
             as_of
           ) do
      age_days = age_days || compute_age_days(latest_date, as_of)

      latest_date =
        latest_date ||
          if(is_integer(age_days),
            do: Date.add(DateTime.to_date(as_of), -age_days),
            else: nil
          )

      {:ok,
       %{
         asset_id: asset_id,
         symbol: Helpers.get(raw, :symbol) || asset_id,
         name: Helpers.get(raw, :name) || Helpers.get(raw, :symbol) || asset_id,
         trend: trend,
         trend_by_date: trend_by_date,
         volatility: volatility,
         realized_volatility_pct: realized_volatility_pct,
         rsi: rsi,
         trend_strength: trend_strength,
         latest_date: latest_date,
         age_days: age_days,
         freshness: freshness,
         observations: observations || 0,
         price: price
       }}
    end
  end

  defp normalize_market(_raw, _policy, _as_of, _default_asset_id),
    do: {:error, :market_must_be_a_map}

  defp require_asset_id(nil), do: {:error, {:missing_field, :market_asset_id}}
  defp require_asset_id(asset_id), do: {:ok, Helpers.id(asset_id)}

  defp resolve_freshness(_raw, explicit, age_days, latest_date, policy, as_of) do
    cond do
      not is_nil(explicit) ->
        Helpers.strict_enum(explicit, @freshness, :stale)

      true ->
        age_days = age_days || compute_age_days(latest_date, as_of)

        cond do
          is_nil(age_days) -> {:ok, :stale}
          age_days <= policy.max_data_age_days -> {:ok, :fresh}
          true -> {:ok, :stale}
        end
    end
  end

  defp compute_age_days(nil, _as_of), do: nil

  defp compute_age_days(%Date{} = latest_date, as_of) do
    Date.diff(DateTime.to_date(as_of), latest_date)
  end

  @doc "Normaliza la tendencia histórica por fecha a un mapa con claves `Date`."
  def normalize_trend_by_date(nil), do: {:ok, %{}}

  def normalize_trend_by_date(trend_by_date) when is_map(trend_by_date) do
    Enum.reduce_while(trend_by_date, {:ok, %{}}, fn {date, trend}, {:ok, acc} ->
      with {:ok, date} <- Helpers.date(date, :trend_by_date_key),
           {:ok, trend} <- Helpers.strict_enum(trend, @trends, :unknown) do
        {:cont, {:ok, Map.put(acc, date, trend)}}
      else
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  def normalize_trend_by_date(entries) when is_list(entries) do
    Enum.reduce_while(entries, {:ok, %{}}, fn entry, {:ok, acc} ->
      date = Helpers.get(entry, :date) || Helpers.get(entry, :time)
      trend = Helpers.get(entry, :trend)

      with {:ok, date} <- Helpers.date(date, :trend_by_date_key),
           {:ok, trend} <- Helpers.strict_enum(trend, @trends, :unknown) do
        {:cont, {:ok, Map.put(acc, date, trend)}}
      else
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  def normalize_trend_by_date(_), do: {:error, :trend_by_date_must_be_a_map_or_list}

  @doc "Precio conocido de un activo dentro del contexto de mercado."
  def price(markets, asset_id) do
    case Map.get(markets, asset_id) do
      nil -> nil
      info -> info.price
    end
  end

  @doc "Convierte el valor de un precio a `Decimal` si es válido."
  def decimal_price(nil), do: nil

  def decimal_price(value) do
    case Money.parse(value) do
      {:ok, decimal} -> decimal
      _ -> nil
    end
  end
end
