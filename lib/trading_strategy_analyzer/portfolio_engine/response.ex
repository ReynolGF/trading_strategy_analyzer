defmodule TradingStrategyAnalyzer.PortfolioEngine.Response do
  @moduledoc """
  Construye la respuesta externa del motor.

  La respuesta es un mapa serializable a JSON. Mantiene la decisión, la
  explicación, la elegibilidad, las restricciones activas, el estado del
  solver y un resumen de la inferencia.

  Los artefactos completos (hechos, traza, problema QP, snapshot) se pueden
  incluir con opciones explícitas para no convertir la respuesta normal en un
  volcado difícil de consumir:

      include_facts: true
      include_trace: true
      include_problem: true
      include_snapshot: true
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Fact
  alias TradingStrategyAnalyzer.PortfolioEngine.Explain
  alias TradingStrategyAnalyzer.PortfolioEngine.Support.JSON

  def build(result, opts \\ []) do
    decision = result.decision
    inference = result.inference
    snapshot = result.snapshot

    response = %{
      engine: "portfolio_declarative_engine",
      engine_version: "1.0.0",
      as_of: snapshot && snapshot.as_of,
      portfolio_id: snapshot && snapshot.portfolio_id,
      snapshot_id: decision[:snapshot_id] || (snapshot && snapshot.id),
      status: decision.status,
      optimality: decision.optimality,
      abstention_reason: normalize_reason(decision.abstention_reason),
      reasons: decision.reasons,
      recommended_strategy_weights: decision.recommended_weights,
      cash_pct: decision.cash_pct,
      current_cash_pct: decision[:current_cash_pct],
      asset_exposures: decision.asset_exposures,
      theoretical_orders: decision.theoretical_orders,
      turnover_pct: decision.turnover_pct,
      estimated_cost: decision.estimated_cost,
      warnings: decision.warnings,
      eligibility: decision.eligibility,
      active_constraints: decision.active_constraints,
      solver: decision.solver,
      out_of_sample: decision[:out_of_sample],
      regime_metrics: decision[:regime_metrics],
      explanation: decision.explanation,
      inference: inference_summary(inference, opts),
      readable_explanation: Explain.lines(result),
      versions: snapshot && snapshot.versions
    }

    response =
      response
      |> maybe_put(:problem, problem_summary(result, opts))
      |> maybe_put(:validation, compact_validation(result.validation))
      |> maybe_put(
        :snapshot,
        snapshot && snapshot.input,
        Keyword.get(opts, :include_snapshot, false)
      )
      |> maybe_put(:facts, inference_facts(inference), Keyword.get(opts, :include_facts, false))
      |> maybe_put(:trace, inference_trace(inference), Keyword.get(opts, :include_trace, false))

    JSON.sanitize(response)
  end

  defp inference_summary(nil, _opts), do: nil

  defp inference_summary(inference, _opts) do
    %{
      status: inference.status,
      iterations: inference.iterations,
      fact_count: length(inference.facts),
      derived_fact_count: length(inference.derived_facts),
      fired_rules: inference.fired_rules,
      conflicts: inference.conflicts,
      unknown: inference.unknown,
      limit: inference.limit
    }
  end

  defp inference_facts(nil), do: nil
  defp inference_facts(inference), do: Enum.map(inference.facts, &Fact.to_map/1)

  defp inference_trace(nil), do: nil
  defp inference_trace(inference), do: inference.trace

  defp problem_summary(result, opts) do
    if Keyword.get(opts, :include_problem, false) do
      case result.compiled do
        %{problem: problem} -> problem
        _ -> nil
      end
    end
  end

  defp compact_validation(nil), do: nil

  defp compact_validation({:ok, validation}) do
    Map.take(validation, [
      :feasible,
      :objective_value,
      :reported_objective,
      :objective_matches,
      :tolerance
    ])
  end

  defp compact_validation({:error, reason}), do: %{feasible: false, reason: reason}

  defp normalize_reason(nil), do: nil
  defp normalize_reason({code, details}), do: %{code: code, details: details}
  defp normalize_reason(reason), do: reason

  defp maybe_put(map, key, value, true) when not is_nil(value), do: Map.put(map, key, value)
  defp maybe_put(map, _key, _value, _include?), do: map

  defp maybe_put(map, key, value) when not is_nil(value), do: Map.put(map, key, value)
  defp maybe_put(map, _key, _value), do: map
end
