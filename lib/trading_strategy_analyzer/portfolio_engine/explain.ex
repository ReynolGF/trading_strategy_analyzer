defmodule TradingStrategyAnalyzer.PortfolioEngine.Explain do
  @moduledoc """
  Traduce la decisión estructurada a una explicación legible.

  No sustituye la respuesta de datos: la complementa. Cada línea responde a
  una pregunta concreta:

  - ¿cuál fue el resultado?;
  - ¿qué estrategias eran elegibles, estaban excluidas o quedaron
    indeterminadas?;
  - ¿qué restricción estuvo activa?;
  - ¿qué solver se usó y con qué estado?;
  - ¿la solución pasó la validación posterior?;
  - ¿por qué se propone, se mantiene o se abstiene?
  """

  def summary(result) do
    case status(result) do
      :proposed ->
        "Se propone una nueva asignación de capital."

      :maintain ->
        "La cartera actual está dentro de la banda de no rebalanceo."

      :abstain ->
        "El motor se abstiene: no hay una asignación admisible que pueda justificar."

      :infeasible ->
        "La política declarada es infactible: no existe ninguna asignación que cumpla."

      _ ->
        "Sin decisión."
    end
  end

  def lines(result) do
    decision = result.decision

    [
      summary(result),
      inference_line(result),
      solver_line(decision),
      validation_line(result.validation)
    ] ++
      eligibility_lines(decision.eligibility) ++
      constraint_lines(decision.active_constraints) ++
      rebalance_lines(decision) ++
      warning_lines(decision.warnings) ++
      abstention_lines(decision) ++
      reason_lines(decision.reasons)
  end

  defp status(result) do
    case result[:decision] do
      nil -> nil
      decision -> decision.status
    end
  end

  defp inference_line(%{inference: nil}), do: "No se ejecutó inferencia."

  defp inference_line(%{inference: inference}) do
    "Inferencia: estado #{inference_status(inference.status)}; " <>
      "#{length(inference.fired_rules)} reglas disparadas; " <>
      "#{length(inference.facts)} hechos; #{length(inference.conflicts)} conflictos; " <>
      "#{length(inference.unknown)} condiciones desconocidas."
  end

  defp inference_status(:complete), do: "completa"
  defp inference_status(:limit_reached), do: "límite alcanzado"
  defp inference_status(other), do: to_string(other)

  defp solver_line(nil), do: "No se invocó un solver."

  defp solver_line(decision) do
    case decision[:solver] do
      nil ->
        "No se invocó un solver."

      solver ->
        backend = solver[:backend] || "desconocido"
        status = solver[:status] || "desconocido"

        proven =
          if solver[:optimality_proven],
            do: "optimalidad demostrada",
            else: "optimalidad no demostrada"

        "Solver #{backend}: estado #{status}; #{proven}; " <>
          "#{solver[:iterations] || 0} iteraciones; violación máxima #{format_number(solver[:max_violation])}."
    end
  end

  defp validation_line(nil), do: "No hubo validación posterior."

  defp validation_line({:ok, validation}) do
    objective =
      if validation[:objective_matches] do
        "el objetivo reportado coincide con el recalculado"
      else
        "el objetivo reportado no coincide con el recalculado"
      end

    "Validación posterior independiente: factible; #{objective}."
  end

  defp validation_line({:error, reason}) do
    "Validación posterior independiente: rechazada (#{inspect(reason)})."
  end

  defp eligibility_lines(nil), do: []

  defp eligibility_lines(entries) when is_list(entries) do
    Enum.map(entries, fn entry ->
      status = eligibility_status(entry.status)
      fit = if entry[:fit], do: " (encaje de régimen: #{entry.fit})", else: ""
      reasons = format_codes(entry[:reasons])

      "Estrategia #{entry.name || entry.profile_id}: #{status}#{fit}#{reasons}."
    end)
  end

  defp eligibility_lines(_), do: []

  defp eligibility_status(:eligible), do: "elegible"
  defp eligibility_status(:excluded), do: "excluida"
  defp eligibility_status(:indeterminate), do: "indeterminada"
  defp eligibility_status(:conflicted), do: "en conflicto"
  defp eligibility_status(:undetermined), do: "sin determinar"
  defp eligibility_status(other), do: to_string(other)

  defp constraint_lines([]), do: ["No hubo restricciones duras activas en la solución."]

  defp constraint_lines(constraints) when is_list(constraints) do
    [
      "Restricciones activas: " <>
        Enum.map_join(constraints, ", ", fn constraint ->
          "#{constraint.id} (#{constraint.type})"
        end)
    ]
  end

  defp constraint_lines(_), do: []

  defp rebalance_lines(decision) do
    cond do
      decision[:status] in [:proposed, :maintain] ->
        [
          "Turnover estimado: #{format_pct(decision[:turnover_pct])}; " <>
            "coste estimado: #{format_number(decision[:estimated_cost])}; " <>
            "efectivo propuesto: #{format_pct(decision[:cash_pct])}."
        ]

      true ->
        []
    end
  end

  defp warning_lines([]), do: []

  defp warning_lines(warnings) when is_list(warnings) do
    ["Advertencias: " <> format_codes(warnings) <> "."]
  end

  defp warning_lines(_), do: []

  defp abstention_lines(%{abstention_reason: nil}), do: []

  defp abstention_lines(%{abstention_reason: reason}) do
    ["Motivo de abstención/infactibilidad: #{format_reason(reason)}."]
  end

  defp abstention_lines(_), do: []

  defp reason_lines([]), do: []

  defp reason_lines(reasons) when is_list(reasons) do
    codes = format_codes(reasons)

    if codes == "" do
      []
    else
      ["Razones de la decisión: " <> String.trim_leading(codes) <> "."]
    end
  end

  defp reason_lines(_), do: []

  defp format_codes(nil), do: ""

  defp format_codes(codes) when is_list(codes) do
    formatted =
      codes
      |> Enum.map(fn
        %{code: code} -> format_reason(code)
        code -> format_reason(code)
      end)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    if formatted == [], do: "", else: " (" <> Enum.join(formatted, ", ") <> ")"
  end

  defp format_codes(code), do: format_codes([code])

  defp format_reason(:inference_limit_reached), do: "la inferencia alcanzó un límite"
  defp format_reason(:inference_conflict), do: "la inferencia produjo hechos contradictorios"

  defp format_reason(:eligibility_conflict),
    do: "la elegibilidad tiene conclusiones contradictorias"

  defp format_reason(:solver_infeasible), do: "el solver demostró infactibilidad"
  defp format_reason(:solver_unsupported), do: "no hay backend de solver disponible"

  defp format_reason(:solver_feasibility_unknown),
    do: "el solver no pudo certificar factibilidad"

  defp format_reason(:post_validation_failed),
    do: "la solución no pasó la validación posterior"

  defp format_reason(:no_eligible_candidates), do: "no hay estrategias elegibles"

  defp format_reason({:returns_unavailable, reason}),
    do: "retornos no disponibles: #{inspect(reason)}"

  defp format_reason({:policy_infeasible, reason}), do: "política infactible: #{inspect(reason)}"
  defp format_reason({:solver_state, state}), do: "el solver terminó en estado #{state}"
  defp format_reason(:inactive_status), do: "estrategia inactiva"
  defp format_reason(:missing_evidence), do: "sin evidencia histórica"
  defp format_reason(:partial_evidence), do: "evidencia parcial"
  defp format_reason(:stale_data), do: "datos de mercado obsoletos"
  defp format_reason(:drawdown_limit), do: "drawdown por encima del límite"
  defp format_reason(:high_drawdown), do: "drawdown alto"
  defp format_reason(:negative_sharpe), do: "Sharpe negativo"
  defp format_reason(:high_volatility), do: "volatilidad alta"

  defp format_reason(:market_volatility_above_tolerance),
    do: "volatilidad superior a la tolerancia"

  defp format_reason(:regime_fit_unfavorable), do: "régimen desfavorable"
  defp format_reason(:trend_regime_unfavorable), do: "tendencia desfavorable"

  defp format_reason(:mean_reversion_regime_unfavorable),
    do: "régimen desfavorable para reversión"

  defp format_reason(:low_cash), do: "efectivo por debajo del mínimo"
  defp format_reason(:invested_above_limit), do: "invertido por encima del máximo"
  defp format_reason(:rebalance_required), do: "rebalanceo requerido"
  defp format_reason(:within_rebalance_band), do: "dentro de la banda de no rebalanceo"
  defp format_reason(:eligible), do: "elegible"
  defp format_reason(:regime_assumption), do: "régimen inferido por categoría"
  defp format_reason(:exposure_assumption), do: "exposición estimada por activo primario"
  defp format_reason(:small_out_of_sample), do: "muestra out-of-sample pequeña"
  defp format_reason(:no_current_strategy_weights), do: "sin mapeo actual de estrategias"

  defp format_reason(:transaction_costs_not_configured),
    do: "costes de transacción no configurados"

  defp format_reason(:missing_price_for_some_assets), do: "faltan precios para algunos activos"
  defp format_reason(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp format_reason(reason) when is_binary(reason), do: reason
  defp format_reason(reason), do: inspect(reason)

  defp format_pct(nil), do: "n/d"
  defp format_pct(%Decimal{} = value), do: Decimal.to_string(value, :normal) <> " %"

  defp format_pct(value) when is_number(value),
    do: :erlang.float_to_binary(value * 1.0, decimals: 4) <> " %"

  defp format_pct(value), do: to_string(value)

  defp format_number(nil), do: "n/d"
  defp format_number(%Decimal{} = value), do: Decimal.to_string(value, :normal)
  defp format_number(value) when is_float(value), do: :erlang.float_to_binary(value, decimals: 6)
  defp format_number(value), do: to_string(value)
end
