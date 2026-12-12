defmodule TradingStrategyAnalyzer.PortfolioEngine.Analysis.Eligibility do
  @moduledoc """
  Resume la elegibilidad derivada por inferencia sin descartar estrategias.

  Cada perfil termina en uno de: `:eligible`, `:excluded`, `:indeterminate`,
  `:conflicted` o `:undetermined`. Los motivos y advertencias se conservan para
  la explicación y la auditoría.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Inference.Result

  def summarize(%Result{} = result, profiles) when is_list(profiles) do
    entries = Enum.map(profiles, &entry(result, &1))

    %{
      all: entries,
      eligible: Enum.filter(entries, &(&1.status == :eligible)),
      excluded: Enum.filter(entries, &(&1.status == :excluded)),
      indeterminate: Enum.filter(entries, &(&1.status == :indeterminate)),
      conflicted: Enum.filter(entries, &(&1.status == :conflicted)),
      undetermined: Enum.filter(entries, &(&1.status == :undetermined)),
      warnings: Enum.flat_map(entries, & &1.warnings),
      inference_status: result.status,
      inference_conflicts: result.conflicts,
      unknown_conditions: result.unknown
    }
  end

  defp entry(%Result{} = result, profile) do
    subject = {:strategy, profile.id}

    eligibility_facts =
      Enum.filter(result.facts, fn fact ->
        fact.subject == subject and fact.predicate == :eligibility
      end)

    statuses = eligibility_facts |> Enum.map(& &1.object) |> Enum.uniq()

    status =
      case statuses do
        [] -> :undetermined
        [status] -> normalize_status(status)
        _ -> :conflicted
      end

    reason_facts =
      Enum.filter(result.facts, fn fact ->
        fact.subject == subject and fact.predicate in [:exclusion_reason, :indeterminate_reason]
      end)

    warning_facts =
      Enum.filter(result.facts, fn fact ->
        fact.subject == subject and fact.predicate == :warning
      end)

    fit_facts =
      Enum.filter(result.facts, fn fact ->
        fact.subject == subject and fact.predicate == :regime_fit
      end)

    fit = fit_facts |> Enum.map(& &1.object) |> Enum.uniq() |> List.first()

    reasons =
      reason_facts
      |> Enum.map(fn fact -> %{code: fact.object, fact_id: fact.id} end)
      |> Enum.uniq_by(& &1.code)

    warnings =
      warning_facts
      |> Enum.map(fn fact -> %{code: fact.object, fact_id: fact.id, profile_id: profile.id} end)
      |> Enum.uniq_by(& &1.code)

    facts = eligibility_facts ++ reason_facts ++ warning_facts ++ fit_facts

    %{
      profile_id: profile.id,
      profile: profile,
      name: profile.name,
      status: status,
      fit: fit,
      reasons:
        if(status == :undetermined,
          do: [%{code: :no_eligibility_fact, fact_id: nil}],
          else: reasons
        ),
      warnings: warnings,
      fact_ids: Enum.map(facts, & &1.id),
      facts: Enum.map(facts, & &1.id)
    }
  end

  defp normalize_status(:eligible), do: :eligible
  defp normalize_status(:excluded), do: :excluded
  defp normalize_status(:indeterminate), do: :indeterminate
  defp normalize_status(_), do: :undetermined
end
