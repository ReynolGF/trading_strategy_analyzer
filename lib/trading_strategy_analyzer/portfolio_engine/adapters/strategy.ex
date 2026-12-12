defmodule TradingStrategyAnalyzer.PortfolioEngine.Adapters.Strategy do
  @moduledoc """
  Adaptador de entrada de estrategias y de su evidencia histórica.

  El motor de portafolio **no ejecuta el DSL de estrategias**. Este adaptador
  recibe el resultado ya calculado de cada estrategia (métricas del backtest,
  serie de retornos o curva de equity) y lo convierte en un
  `Analysis.StrategyProfile`.

  Esa es la frontera entre la generación de señales/backtesting y este motor de
  portafolio:

      DSL de estrategias  ->  backtest  ->  métricas/retornos
                                              │
                                              ▼
                                    StrategyProfile
                                              │
                                              ▼
                              hechos -> reglas -> optimización

  La evidencia se resume, no se reinterpreta. Si falta, el perfil queda
  `:missing`; si es parcial, queda `:partial` y la inferencia lo tratará como
  indeterminado, nunca como exclusión silenciosa.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Adapters.{Helpers, Market}
  alias TradingStrategyAnalyzer.PortfolioEngine.Analysis.{Statistics, StrategyProfile}
  alias TradingStrategyAnalyzer.PortfolioEngine.Support.Money

  @category_regimes %{
    trend_following: [:bullish, :sideways],
    momentum: [:bullish, :sideways],
    mean_reversion: [:sideways, :bearish],
    other: [:bullish, :bearish, :sideways]
  }

  @known_regimes [:bullish, :bearish, :sideways, :high_volatility, :low_volatility]

  @statuses [
    {"active", :active},
    {"draft", :draft},
    {"paused", :paused},
    {"archived", :archived},
    {"unknown", :unknown}
  ]

  def load(strategies, market, policy) when is_list(strategies) do
    strategies
    |> Enum.reduce_while({:ok, []}, fn strategy, {:ok, profiles} ->
      case build_profile(strategy, market, policy) do
        {:ok, profile} -> {:cont, {:ok, [profile | profiles]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, profiles} -> {:ok, Enum.reverse(profiles)}
      error -> error
    end
  end

  def load(_strategies, _market, _policy), do: {:error, :strategies_must_be_a_list}

  defp build_profile(raw, market, policy) when is_map(raw) do
    with {:ok, id} <- fetch_id(raw),
         {:ok, version} <- fetch_version(raw),
         {:ok, status} <- Helpers.strict_enum(Helpers.get(raw, :status), @statuses, :unknown),
         {:ok, category} <- fetch_category(raw),
         {:ok, primary_asset_id} <- fetch_primary_asset_id(raw),
         {:ok, supported_regimes, regime_source} <-
           fetch_regimes(raw, category),
         {:ok, exposures, exposure_source} <-
           fetch_exposures(raw, primary_asset_id),
         {:ok, volatility_tolerance_pct} <- fetch_volatility_tolerance(raw),
         {:ok, backtest} <- fetch_backtest(raw),
         {:ok, returns} <- fetch_returns(raw, backtest),
         {:ok, metrics} <- fetch_metrics(raw, backtest),
         {:ok, trend_by_date} <- fetch_trend_by_date(raw, backtest, market, primary_asset_id) do
      market_info = Map.get(market, primary_asset_id, unknown_market())

      {in_sample, out_of_sample} = Statistics.split_returns(returns)
      out_of_sample_metrics = Statistics.summarize_returns(out_of_sample, 252)
      regime_metrics = regime_metrics(returns, trend_by_date)

      evidence_status =
        evidence_status(
          backtest,
          metrics,
          in_sample,
          market_info,
          supported_regimes,
          policy
        )

      warnings =
        warnings(
          backtest,
          regime_source,
          exposure_source,
          out_of_sample_metrics,
          metrics,
          evidence_status
        )

      assumptions =
        []
        |> maybe_assumption(regime_source == :category_default, "regime_from_category")
        |> maybe_assumption(
          exposure_source == :primary_asset_default,
          "exposure_from_primary_asset"
        )
        |> maybe_assumption(true, "out_of_sample_holdout_20_pct")

      {:ok,
       %StrategyProfile{
         id: id,
         name: Helpers.get(raw, :name) || id,
         version: version,
         status: status,
         category: category,
         supported_regimes: supported_regimes,
         volatility_tolerance_pct: volatility_tolerance_pct,
         max_drawdown_pct: metrics.max_drawdown_pct,
         annualized_return_pct: metrics.annualized_return_pct,
         sharpe: metrics.sharpe,
         volatility_pct: metrics.volatility_pct,
         exposures: exposures,
         return_series: returns,
         in_sample_return_series: in_sample,
         out_of_sample_return_series: out_of_sample,
         out_of_sample_metrics: out_of_sample_metrics,
         regime_metrics: regime_metrics,
         evidence_status: evidence_status,
         data_freshness: if(backtest, do: market_info.freshness, else: :stale),
         primary_asset_id: primary_asset_id,
         primary_asset_symbol:
           help_symbol(raw, backtest) || (primary_asset_id && market_info.symbol),
         market_trend: if(backtest, do: market_info.trend, else: :unknown),
         market_volatility: if(backtest, do: market_info.volatility, else: :unknown),
         warnings: warnings,
         provenance:
           provenance(raw, backtest, primary_asset_id, returns, in_sample, out_of_sample),
         assumptions: assumptions
       }}
    end
  end

  defp build_profile(_raw, _market, _policy), do: {:error, :strategy_must_be_a_map}

  defp fetch_id(raw) do
    case Helpers.get(raw, :id) do
      nil -> {:error, {:missing_field, :strategy_id}}
      value -> {:ok, Helpers.id(value)}
    end
  end

  defp fetch_version(raw) do
    case Helpers.get(raw, :version) do
      nil -> {:ok, 1}
      value -> {:ok, value}
    end
  end

  defp fetch_category(raw) do
    definition = definition(raw)
    tags = Helpers.get(raw, :tags) || Helpers.get(definition, :tags) || []
    explicit = Helpers.get(raw, :category) || Helpers.get(definition, :category)

    category =
      cond do
        not is_nil(explicit) -> normalize_category(explicit)
        true -> category_from_tags(tags)
      end

    {:ok, category}
  end

  defp fetch_primary_asset_id(raw) do
    backtest = Helpers.get(raw, :backtest)

    value =
      Helpers.get(raw, :primary_asset_id) ||
        Helpers.get(raw, :asset_id) ||
        (is_map(backtest) && Helpers.get(backtest, :asset_id)) ||
        first_exposure_asset(raw)

    {:ok, Helpers.id(value)}
  end

  defp first_exposure_asset(raw) do
    exposures =
      Helpers.get(raw, :exposures) ||
        Helpers.get(raw, :asset_exposures) ||
        Helpers.get(definition(raw), :asset_exposures) ||
        %{}

    if is_map(exposures) do
      exposures |> Map.keys() |> List.first() |> Helpers.id()
    end
  end

  defp fetch_regimes(raw, category) do
    definition = definition(raw)

    raw_regimes =
      Helpers.get(raw, :supported_regimes) || Helpers.get(definition, :supported_regimes)

    normalized = normalize_regimes(raw_regimes)

    cond do
      normalized != [] ->
        {:ok, normalized, :explicit}

      true ->
        {:ok, Map.get(@category_regimes, category, []), :category_default}
    end
  end

  defp normalize_regimes(regimes) when is_list(regimes) do
    regimes
    |> Enum.map(fn value ->
      normalized = value |> to_string() |> String.downcase()

      Enum.find_value(@known_regimes, fn regime ->
        if Atom.to_string(regime) == normalized, do: regime
      end)
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp normalize_regimes(_), do: []

  defp fetch_exposures(raw, primary_asset_id) do
    definition = definition(raw)

    raw_exposures =
      Helpers.get(raw, :exposures) ||
        Helpers.get(raw, :asset_exposures) ||
        Helpers.get(definition, :asset_exposures) ||
        Helpers.get(definition, :exposures)

    case normalize_exposures(raw_exposures) do
      {:ok, exposures} when map_size(exposures) > 0 ->
        {:ok, exposures, :explicit}

      {:ok, _exposures} ->
        exposures = if primary_asset_id, do: %{primary_asset_id => Decimal.new("1")}, else: %{}
        {:ok, exposures, :primary_asset_default}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp normalize_exposures(nil), do: {:ok, %{}}

  defp normalize_exposures(exposures) when is_map(exposures) do
    Enum.reduce_while(exposures, {:ok, %{}}, fn {asset_id, value}, {:ok, acc} ->
      case Helpers.decimal(value, {:exposure, asset_id}) do
        {:ok, decimal} ->
          scaled =
            if Money.gt?(decimal, 1) do
              Money.div(decimal, 100)
            else
              decimal
            end

          {:cont, {:ok, Map.put(acc, Helpers.id(asset_id), scaled)}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
  end

  defp normalize_exposures(_), do: {:ok, %{}}

  defp fetch_volatility_tolerance(raw) do
    definition = definition(raw)

    value =
      Helpers.get(raw, :volatility_tolerance_pct) ||
        Helpers.get(definition, :volatility_tolerance_pct) ||
        "4.0"

    Helpers.decimal(value, :volatility_tolerance_pct)
  end

  defp fetch_trend_by_date(raw, backtest, market, primary_asset_id) do
    market_trends =
      market
      |> Map.get(primary_asset_id, %{})
      |> Map.get(:trend_by_date, %{})

    raw_trends =
      Helpers.get(backtest, :trend_by_date) ||
        Helpers.get(raw, :trend_by_date)

    case raw_trends do
      nil ->
        {:ok, market_trends}

      trends ->
        case Market.normalize_trend_by_date(trends) do
          {:ok, normalized} -> {:ok, Map.merge(market_trends, normalized)}
          error -> error
        end
    end
  end

  defp fetch_backtest(raw) do
    backtest = Helpers.get(raw, :backtest)

    cond do
      is_map(backtest) ->
        {:ok, backtest}

      has_backtest_data?(raw) ->
        {:ok, %{}}

      true ->
        {:ok, nil}
    end
  end

  defp has_backtest_data?(raw) do
    Helpers.get(raw, :metrics) != nil or
      Helpers.get(raw, :summary) != nil or
      Helpers.get(raw, :return_series) != nil or
      Helpers.get(raw, :equity_curve) != nil or
      Helpers.get(raw, :backtest_id) != nil
  end

  defp fetch_returns(_raw, nil), do: {:ok, []}

  defp fetch_returns(raw, backtest) do
    direct =
      Helpers.get(backtest, :return_series) ||
        Helpers.get(raw, :return_series)

    equity =
      Helpers.get(backtest, :equity_curve) ||
        Helpers.get(raw, :equity_curve)

    cond do
      is_list(direct) and direct != [] ->
        parse_returns(direct)

      is_list(equity) and equity != [] ->
        returns_from_equity(equity)

      true ->
        {:ok, []}
    end
  end

  defp parse_returns(entries) do
    entries
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {entry, index}, {:ok, acc} ->
      date = Helpers.get(entry, :date) || Helpers.get(entry, :time)
      value = Helpers.get(entry, :return) || Helpers.get(entry, :value)

      with {:ok, datetime} <- Helpers.datetime(date, {:return_date, index}),
           {:ok, decimal} <- Helpers.decimal(value, {:return_value, index}) do
        {:cont, {:ok, [{datetime, decimal} | acc]}}
      else
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, returns} ->
        {:ok,
         returns
         |> Enum.reverse()
         |> Enum.sort_by(fn {date, _value} -> DateTime.to_unix(date) end)
         |> Enum.uniq_by(fn {date, _value} -> date end)}

      error ->
        error
    end
  end

  defp returns_from_equity(points) do
    points
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {point, index}, {:ok, acc} ->
      time = Helpers.get(point, :time) || Helpers.get(point, :date)
      value = Helpers.get(point, :value)

      with {:ok, datetime} <- Helpers.datetime(time, {:equity_time, index}),
           {:ok, decimal} <- Helpers.decimal(value, {:equity_value, index}) do
        {:cont, {:ok, [%{"time" => DateTime.to_iso8601(datetime), "value" => decimal} | acc]}}
      else
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, normalized} -> {:ok, Statistics.equity_to_returns(Enum.reverse(normalized))}
      error -> error
    end
  end

  defp fetch_metrics(_raw, nil) do
    {:ok,
     %{
       max_drawdown_pct: nil,
       annualized_return_pct: nil,
       sharpe: nil,
       volatility_pct: nil
     }}
  end

  defp fetch_metrics(raw, backtest) do
    metrics =
      Helpers.get(backtest, :metrics) ||
        Helpers.get(backtest, :summary) ||
        Helpers.get(raw, :metrics) ||
        Helpers.get(raw, :summary) ||
        %{}

    with {:ok, max_drawdown_pct} <-
           metric(metrics, [:max_drawdown_pct, :max_drawdown], :max_drawdown_pct),
         {:ok, annualized_return_pct} <-
           metric(
             metrics,
             [:annualized_return_pct, :annualized_return],
             :annualized_return_pct
           ),
         {:ok, sharpe} <- metric(metrics, [:sharpe, :sharpe_ratio], :sharpe),
         {:ok, volatility_pct} <-
           metric(metrics, [:volatility_pct, :volatility], :volatility_pct) do
      {:ok,
       %{
         max_drawdown_pct: max_drawdown_pct,
         annualized_return_pct: annualized_return_pct,
         sharpe: sharpe,
         volatility_pct: volatility_pct
       }}
    end
  end

  defp metric(metrics, keys, field) do
    value =
      Enum.find_value(keys, fn key ->
        case Helpers.get(metrics, key) do
          nil -> nil
          value -> value
        end
      end)

    Helpers.decimal_or_nil(value, field)
  end

  defp evidence_status(nil, _metrics, _in_sample, _market_info, _regimes, _policy), do: :missing

  defp evidence_status(_backtest, metrics, in_sample, market_info, regimes, policy) do
    cond do
      length(in_sample) < policy.min_observations -> :partial
      market_info.trend == :unknown -> :partial
      regimes == [] -> :partial
      is_nil(metrics.max_drawdown_pct) or is_nil(metrics.annualized_return_pct) -> :partial
      true -> :complete
    end
  end

  defp warnings(nil, _regime_source, _exposure_source, _out, _metrics, _evidence) do
    [
      %{
        code: :no_completed_backtest,
        detail: "No hay backtest completado; la estrategia no participa en la optimización."
      }
    ]
  end

  defp warnings(
         _backtest,
         regime_source,
         exposure_source,
         out_of_sample_metrics,
         _metrics,
         evidence_status
       ) do
    []
    |> maybe_warning(
      regime_source == :category_default,
      :regime_assumption,
      "Los regímenes soportados se infirieron de la categoría/tags, no de metadata explícita."
    )
    |> maybe_warning(
      exposure_source == :primary_asset_default,
      :exposure_assumption,
      "La exposición se aproxima al activo primario (100 %); no viene de metadata explícita."
    )
    |> maybe_warning(
      out_of_sample_metrics.observations < 5,
      :small_out_of_sample,
      "La ventana out-of-sample tiene pocas observaciones; su diagnóstico es indicativo."
    )
    |> maybe_warning(
      evidence_status == :partial,
      :partial_evidence,
      "La evidencia está incompleta; la inferencia la tratará como indeterminada."
    )
  end

  defp provenance(raw, nil, primary_asset_id, returns, in_sample, out_of_sample) do
    %{
      strategy_id: Helpers.id(Helpers.get(raw, :id)),
      strategy_version: Helpers.get(raw, :version) || 1,
      asset_id: primary_asset_id,
      observations: length(returns),
      in_sample_observations: length(in_sample),
      out_of_sample_observations: length(out_of_sample),
      estimation_window: :in_sample_80_pct
    }
  end

  defp provenance(raw, backtest, primary_asset_id, returns, in_sample, out_of_sample) do
    %{
      strategy_id: Helpers.id(Helpers.get(raw, :id)),
      strategy_version: Helpers.get(raw, :version) || 1,
      backtest_id: Helpers.get(backtest, :id) || Helpers.get(raw, :backtest_id),
      backtest_completed_at:
        Helpers.get(backtest, :completed_at) || Helpers.get(raw, :backtest_completed_at),
      asset_id: primary_asset_id,
      asset_symbol: Helpers.get(backtest, :asset_symbol) || Helpers.get(raw, :asset_symbol),
      interval: Helpers.get(backtest, :interval) || Helpers.get(raw, :interval),
      observations: length(returns),
      in_sample_observations: length(in_sample),
      out_of_sample_observations: length(out_of_sample),
      estimation_window: :in_sample_80_pct,
      expected_return_source: "sample_mean_annualized_in_sample",
      risk_source: "sample_covariance_annualized_in_sample"
    }
  end

  defp regime_metrics(returns, trend_by_date) do
    returns
    |> Enum.reduce(%{}, fn {date, value}, acc ->
      regime = Map.get(trend_by_date, DateTime.to_date(date), :unknown)
      Map.update(acc, regime, [value], &[value | &1])
    end)
    |> Map.new(fn {regime, values} ->
      {regime, Statistics.summarize_returns(Enum.reverse(values), 252)}
    end)
  end

  defp help_symbol(raw, nil), do: Helpers.get(raw, :asset_symbol)

  defp help_symbol(raw, backtest) do
    Helpers.get(backtest, :asset_symbol) || Helpers.get(raw, :asset_symbol)
  end

  defp definition(raw) do
    case Helpers.get(raw, :definition) do
      %{} = definition -> definition
      _ -> %{}
    end
  end

  defp normalize_category(value) when is_atom(value) do
    if value in [:trend_following, :mean_reversion, :momentum, :other] do
      value
    else
      :other
    end
  end

  defp normalize_category(value) when is_binary(value) do
    case String.downcase(value) do
      "trend" -> :trend_following
      "trend_following" -> :trend_following
      "trend-following" -> :trend_following
      "mean_reversion" -> :mean_reversion
      "mean-reversion" -> :mean_reversion
      "reversal" -> :mean_reversion
      "momentum" -> :momentum
      _ -> :other
    end
  end

  defp normalize_category(_), do: :other

  defp category_from_tags(tags) when is_list(tags) do
    normalized = tags |> Enum.map(&to_string/1) |> Enum.map(&String.downcase/1)

    cond do
      Enum.any?(normalized, &(&1 in ["trend", "crossover", "trend-following"])) ->
        :trend_following

      Enum.any?(normalized, &(&1 in ["mean-reversion", "reversal", "reversion"])) ->
        :mean_reversion

      Enum.any?(normalized, &(&1 in ["momentum", "macd"])) ->
        :momentum

      true ->
        :other
    end
  end

  defp category_from_tags(_), do: :other

  defp unknown_market do
    %{
      asset_id: nil,
      symbol: nil,
      trend: :unknown,
      trend_by_date: %{},
      volatility: :unknown,
      realized_volatility_pct: nil,
      rsi: nil,
      trend_strength: nil,
      latest_date: nil,
      age_days: nil,
      freshness: :stale,
      observations: 0
    }
  end

  defp maybe_warning(warnings, true, code, detail) do
    [%{code: code, detail: detail} | warnings]
  end

  defp maybe_warning(warnings, false, _code, _detail), do: warnings

  defp maybe_assumption(assumptions, true, value), do: [value | assumptions]
  defp maybe_assumption(assumptions, false, _value), do: assumptions
end
