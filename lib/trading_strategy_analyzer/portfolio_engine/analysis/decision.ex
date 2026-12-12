defmodule TradingStrategyAnalyzer.PortfolioEngine.Analysis.Decision do
  @moduledoc """
  Convierte inferencia, solución y validación en una decisión explicable.

  Una decisión puede ser `:proposed`, `:maintain`, `:abstain` o `:infeasible`.
  La abstención es un resultado de primera clase: no se inventa una asignación
  cuando faltan datos, hay conflictos, el solver falla o la validación posterior
  rechaza la solución.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Inference.Result
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.{Problem, Solution}

  def from_success(%{
        inference: %Result{} = inference,
        eligibility: eligibility,
        compiled: compiled,
        solution: %Solution{} = solution,
        validation: validation,
        proposal: proposal,
        policy: policy,
        snapshot: snapshot
      }) do
    cond do
      inference.status != :complete ->
        abstain(:inference_limit_reached, %{
          inference: inference,
          eligibility: eligibility,
          snapshot: snapshot,
          policy: policy
        })

      inference.conflicts != [] ->
        abstain(:inference_conflict, %{
          inference: inference,
          eligibility: eligibility,
          snapshot: snapshot,
          policy: policy
        })

      eligibility.conflicted != [] ->
        abstain(:eligibility_conflict, %{
          inference: inference,
          eligibility: eligibility,
          snapshot: snapshot,
          policy: policy
        })

      solution.status == :infeasible ->
        infeasible(:solver_infeasible, %{
          inference: inference,
          eligibility: eligibility,
          snapshot: snapshot,
          policy: policy,
          compiled: compiled,
          solution: solution
        })

      solution.status == :unsupported ->
        abstain(:solver_unsupported, %{
          inference: inference,
          eligibility: eligibility,
          snapshot: snapshot,
          policy: policy,
          solution: solution
        })

      solution.status == :feasibility_unknown ->
        abstain(:solver_feasibility_unknown, %{
          inference: inference,
          eligibility: eligibility,
          snapshot: snapshot,
          policy: policy,
          solution: solution
        })

      solution.status in [:timeout, :error, :unbounded] ->
        abstain({:solver_state, solution.status}, %{
          inference: inference,
          eligibility: eligibility,
          snapshot: snapshot,
          policy: policy,
          solution: solution
        })

      match?({:error, _}, validation) ->
        abstain(:post_validation_failed, %{
          inference: inference,
          eligibility: eligibility,
          snapshot: snapshot,
          policy: policy,
          solution: solution,
          validation: validation
        })

      true ->
        status = if proposal[:requires_rebalance?], do: :proposed, else: :maintain

        %{
          status: status,
          optimality: if(solution.status == :optimal, do: :proven, else: :not_proven),
          abstention_reason: nil,
          reasons:
            base_reasons(eligibility) ++
              proposal_reasons(proposal) ++ solver_warnings(solution),
          recommended_weights: proposal.strategy_weights,
          cash_pct: proposal.cash_pct,
          current_cash_pct: proposal.current_cash_pct,
          asset_exposures: proposal.asset_exposures,
          theoretical_orders: proposal.theoretical_orders,
          turnover_pct: proposal.turnover_pct,
          estimated_cost: proposal.estimated_cost,
          rebalance: proposal,
          active_constraints: active_constraints(compiled.problem, solution),
          out_of_sample: compiled.problem.metadata.out_of_sample,
          regime_metrics: compiled.problem.metadata.regime_metrics,
          solver: solver_summary(solution),
          eligibility: compact_eligibility(eligibility),
          warnings:
            proposal.warnings ++
              inference.unknown ++
              Map.get(compiled, :warnings, []),
          explanation: %{
            eligibility: compact_eligibility(eligibility),
            active_constraints: active_constraints(compiled.problem, solution),
            formulation: compiled.problem.metadata.formulation,
            solver: solution.solver,
            solver_diagnostics: solution.diagnostics,
            return_metadata: compiled.problem.metadata.return_metadata,
            estimation_window: compiled.problem.metadata.estimation_window,
            out_of_sample: compiled.problem.metadata.out_of_sample,
            regime_metrics: compiled.problem.metadata.regime_metrics,
            assumptions: compiled.problem.metadata.assumptions,
            policy:
              TradingStrategyAnalyzer.PortfolioEngine.Core.Constraints.Policy.to_map(policy),
            snapshot_id: snapshot.id,
            versions: snapshot.versions,
            post_validation: validation
          },
          snapshot_id: snapshot.id
        }
    end
  end

  def no_candidates(reason, %{
        inference: inference,
        eligibility: eligibility,
        snapshot: snapshot,
        policy: policy
      }) do
    abstain(
      reason,
      %{
        inference: inference,
        eligibility: eligibility,
        snapshot: snapshot,
        policy: policy
      },
      %{
        eligible: [],
        excluded: compact_entries(eligibility.excluded),
        indeterminate: compact_entries(eligibility.indeterminate),
        undetermined: compact_entries(eligibility.undetermined)
      }
    )
  end

  def policy_infeasible(reason, %{
        inference: inference,
        eligibility: eligibility,
        snapshot: snapshot,
        policy: policy,
        problem: problem
      }) do
    infeasible(
      {:policy_infeasible, reason},
      %{
        inference: inference,
        eligibility: eligibility,
        snapshot: snapshot,
        policy: policy,
        compiled: %{problem: problem}
      },
      %{problem: Problem.to_map(problem)}
    )
  end

  def failed(reason, context) do
    snapshot = context[:snapshot]
    policy = context[:policy]

    %{
      status: :abstain,
      optimality: :not_applicable,
      abstention_reason: reason,
      reasons: [reason],
      recommended_weights: [],
      cash_pct: nil,
      asset_exposures: %{},
      theoretical_orders: [],
      turnover_pct: nil,
      estimated_cost: nil,
      rebalance: nil,
      active_constraints: [],
      solver: nil,
      eligibility: %{},
      warnings: [],
      explanation: %{
        error: inspect(reason),
        policy:
          policy && TradingStrategyAnalyzer.PortfolioEngine.Core.Constraints.Policy.to_map(policy),
        snapshot_id: snapshot && snapshot.id,
        versions: snapshot && snapshot.versions
      },
      snapshot_id: snapshot && snapshot.id
    }
  end

  defp abstain(reason, context, extra \\ %{}) do
    %{
      status: :abstain,
      optimality: :not_applicable,
      abstention_reason: reason,
      reasons: [reason],
      recommended_weights: [],
      cash_pct: nil,
      asset_exposures: %{},
      theoretical_orders: [],
      turnover_pct: nil,
      estimated_cost: nil,
      rebalance: nil,
      active_constraints: [],
      solver: context[:solution] && solver_summary(context.solution),
      eligibility: compact_eligibility(context.eligibility),
      warnings: (context[:inference] && context.inference.unknown) || [],
      explanation:
        Map.merge(
          %{
            eligibility: compact_eligibility(context.eligibility),
            excluded: compact_entries(context.eligibility.excluded),
            indeterminate: compact_entries(context.eligibility.indeterminate),
            undetermined: compact_entries(context.eligibility.undetermined),
            policy:
              TradingStrategyAnalyzer.PortfolioEngine.Core.Constraints.Policy.to_map(
                context.policy
              ),
            snapshot_id: context.snapshot.id,
            versions: context.snapshot.versions
          },
          extra
        ),
      snapshot_id: context.snapshot.id
    }
  end

  defp infeasible(reason, context, extra \\ %{}) do
    %{
      status: :infeasible,
      optimality: :not_applicable,
      abstention_reason: reason,
      reasons: [reason],
      recommended_weights: [],
      cash_pct: nil,
      asset_exposures: %{},
      theoretical_orders: [],
      turnover_pct: nil,
      estimated_cost: nil,
      rebalance: nil,
      active_constraints: [],
      solver: context[:solution] && solver_summary(context.solution),
      eligibility: compact_eligibility(context.eligibility),
      warnings: (context[:inference] && context.inference.unknown) || [],
      explanation:
        Map.merge(
          %{
            eligibility: compact_eligibility(context.eligibility),
            excluded: compact_entries(context.eligibility.excluded),
            indeterminate: compact_entries(context.eligibility.indeterminate),
            undetermined: compact_entries(context.eligibility.undetermined),
            policy:
              TradingStrategyAnalyzer.PortfolioEngine.Core.Constraints.Policy.to_map(
                context.policy
              ),
            snapshot_id: context.snapshot.id,
            versions: context.snapshot.versions
          },
          extra
        ),
      snapshot_id: context.snapshot.id
    }
  end

  defp base_reasons(eligibility) do
    eligibility.eligible
    |> Enum.map(fn entry ->
      %{code: :eligible, profile_id: entry.profile_id, name: entry.name}
    end)
  end

  defp proposal_reasons(proposal) do
    if proposal[:requires_rebalance?] do
      [%{code: :rebalance_required, max_delta_pct: proposal.max_delta_pct}]
    else
      [%{code: :within_rebalance_band, max_delta_pct: proposal.max_delta_pct}]
    end
  end

  defp solver_warnings(%Solution{} = solution) do
    Enum.map(solution.warnings, fn warning -> %{code: warning, source: :solver} end)
  end

  defp solver_summary(%Solution{} = solution) do
    %{
      status: solution.status,
      backend: solution.solver[:backend],
      version: solution.solver[:version],
      optimality_proven: solution.status == :optimal,
      warnings: solution.warnings,
      iterations: solution.diagnostics[:iterations],
      max_violation: solution.diagnostics[:max_violation]
    }
  end

  defp compact_eligibility(eligibility) do
    Enum.map(eligibility.all, fn entry ->
      %{
        profile_id: entry.profile_id,
        name: entry.name,
        status: entry.status,
        fit: entry.fit,
        reasons: entry.reasons,
        warnings: entry.warnings
      }
    end)
  end

  defp compact_entries(entries) do
    Enum.map(entries, fn entry ->
      %{
        profile_id: entry.profile_id,
        name: entry.name,
        status: entry.status,
        fit: entry.fit,
        reasons: entry.reasons,
        warnings: entry.warnings
      }
    end)
  end

  defp active_constraints(problem, solution) do
    active = MapSet.new(solution.active_constraints)

    problem.constraints
    |> Enum.filter(&MapSet.member?(active, &1.id))
    |> Enum.map(fn constraint ->
      %{
        id: constraint_id_string(constraint.id),
        type: constraint.type,
        rhs: constraint.rhs,
        source: constraint.source,
        slack: solution.slacks[constraint.id]
      }
    end)
  end

  defp constraint_id_string(id) when is_tuple(id) do
    id
    |> Tuple.to_list()
    |> Enum.map_join(":", &to_string/1)
  end

  defp constraint_id_string(id), do: to_string(id)
end
