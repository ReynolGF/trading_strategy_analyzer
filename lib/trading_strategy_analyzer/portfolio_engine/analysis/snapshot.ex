defmodule TradingStrategyAnalyzer.PortfolioEngine.Analysis.Snapshot do
  @moduledoc """
  Snapshot inmutable y hasheable de una corrida de análisis.

  El hash se calcula sobre una representación canónica (claves ordenadas) de
  los datos, versiones y política. No incluye timestamps de ejecución variables
  más allá de `as_of`, que forma parte explícita del snapshot.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.Solver
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Rules.DefaultRules
  alias TradingStrategyAnalyzer.PortfolioEngine.Support.JSON

  @engine_version "1.0.0"

  def build(portfolio, valuation, profiles, market, policy, opts \\ []) do
    as_of = Keyword.get(opts, :as_of, DateTime.utc_now() |> DateTime.truncate(:second))
    current_strategy_weights = Keyword.get(opts, :current_strategy_weights)
    policy_record = Keyword.get(opts, :policy_record)

    input = %{
      as_of: as_of,
      portfolio: %{
        id: portfolio.id,
        base_currency: portfolio.base_currency,
        cash: valuation.cash,
        total_value: valuation.total_value,
        strategy_weights: current_strategy_weights,
        asset_weights:
          Map.new(valuation.rows, fn row ->
            {row.asset_id, %{symbol: row.symbol, weight: row.weight, value: row.value}}
          end)
      },
      strategies:
        Enum.map(profiles, fn profile ->
          %{
            id: profile.id,
            name: profile.name,
            version: profile.version,
            status: profile.status,
            category: profile.category,
            supported_regimes: profile.supported_regimes,
            evidence_status: profile.evidence_status,
            data_freshness: profile.data_freshness,
            primary_asset_id: profile.primary_asset_id,
            max_drawdown_pct: profile.max_drawdown_pct,
            annualized_return_pct: profile.annualized_return_pct,
            sharpe: profile.sharpe,
            volatility_pct: profile.volatility_pct,
            exposures: profile.exposures,
            out_of_sample_metrics: profile.out_of_sample_metrics,
            regime_metrics: profile.regime_metrics,
            backtest_id: profile.provenance[:backtest_id],
            assumptions: profile.assumptions
          }
        end),
      market:
        Map.new(market, fn {asset_id, info} ->
          {asset_id,
           %{
             symbol: info.symbol,
             trend: info.trend,
             volatility: info.volatility,
             realized_volatility_pct: info[:realized_volatility_pct],
             rsi: info[:rsi],
             trend_strength: info[:trend_strength],
             latest_date: info.latest_date,
             age_days: info.age_days,
             freshness: info.freshness,
             observations: info.observations
           }}
        end),
      policy: TradingStrategyAnalyzer.PortfolioEngine.Core.Constraints.Policy.to_map(policy),
      versions: %{
        engine: @engine_version,
        rules: DefaultRules.version(),
        policy: policy.version,
        investment_policy:
          policy_record && %{id: policy_record.id, version: policy_record.version},
        solver: solver_metadata()
      }
    }

    canonical = canonical(input)

    hash =
      canonical
      |> :erlang.term_to_binary([:deterministic])
      |> then(&:crypto.hash(:sha256, &1))
      |> Base.encode16(case: :lower)

    %{
      id: hash,
      as_of: as_of,
      portfolio_id: portfolio.id,
      base_currency: portfolio.base_currency,
      input: canonical,
      versions: %{
        engine: @engine_version,
        rules: DefaultRules.version(),
        policy: policy.version,
        investment_policy:
          policy_record && %{id: policy_record.id, version: policy_record.version},
        solver: solver_metadata()
      },
      data_sources: data_sources(profiles, market)
    }
  end

  def to_map(%{} = snapshot) do
    JSON.sanitize(snapshot)
  end

  defp solver_metadata do
    backend = Solver.configured_backend()

    %{
      backend: inspect(backend),
      capabilities: Solver.capabilities(backend)
    }
  end

  defp data_sources(profiles, market) do
    strategy_sources =
      profiles
      |> Enum.filter(& &1.provenance[:backtest_id])
      |> Enum.map(fn profile ->
        %{
          kind: :backtest,
          ref: profile.provenance[:backtest_id],
          strategy_id: profile.id,
          completed_at: profile.provenance[:backtest_completed_at],
          asset_id: profile.provenance[:asset_id]
        }
      end)

    market_sources =
      Enum.map(market, fn {asset_id, info} ->
        %{
          kind: :market_data,
          ref: asset_id,
          latest_date: info.latest_date,
          freshness: info.freshness,
          observations: info.observations
        }
      end)

    strategy_sources ++ market_sources
  end

  defp canonical(%DateTime{} = value), do: DateTime.to_iso8601(value)
  defp canonical(%Date{} = value), do: Date.to_iso8601(value)
  defp canonical(%Decimal{} = value), do: Decimal.to_string(value)
  defp canonical(value) when is_tuple(value), do: value |> Tuple.to_list() |> canonical()
  defp canonical(value) when is_list(value), do: Enum.map(value, &canonical/1)

  defp canonical(%{} = value) when not is_struct(value) do
    value
    |> Enum.map(fn {key, val} -> {to_string(key), canonical(val)} end)
    |> Enum.sort_by(fn {key, _} -> key end)
    |> Map.new()
  end

  defp canonical(value) when is_atom(value), do: Atom.to_string(value)
  defp canonical(value), do: value
end
