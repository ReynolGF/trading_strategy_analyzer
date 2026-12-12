defmodule TradingStrategyAnalyzer.PortfolioEngine.Analysis.Pipeline do
  @moduledoc """
  Orquestador puro del motor declarativo de portafolio.

  Recibe un contexto ya normalizado por los adaptadores y ejecuta el flujo
  completo sin Ecto, sin Phoenix, sin Oban y sin acceso a red:

      snapshot reproducible
              │
              ▼
      hechos tipados
              │
              ▼
      forward chaining (reglas como datos)
              │
              ▼
      elegibilidad explicada
              │
              ▼
      política -> restricciones duras y preferencias
              │
              ▼
      problema QP neutral -> solver
              │
              ▼
      validación posterior independiente
              │
              ▼
      propuesta de rebalanceo -> decisión explicable

  El pipeline no persiste la corrida. Devuelve todos los artefactos necesarios
  para que una capa futura (API, LiveView, Oban o base de datos) los guarde o
  los muestre.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Constraints.Compiler
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Inference
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.Solver
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Rules.DefaultRules
  alias TradingStrategyAnalyzer.PortfolioEngine.Adapters.Helpers

  alias TradingStrategyAnalyzer.PortfolioEngine.Analysis.{
    Decision,
    Eligibility,
    KnowledgeBuilder,
    RebalancePlanner,
    Snapshot,
    SolutionValidator
  }

  def run(input, opts \\ []) do
    snapshot =
      Snapshot.build(
        input.portfolio,
        input.valuation,
        input.profiles,
        input.market,
        input.policy,
        as_of: input.as_of,
        current_strategy_weights: input.current_strategy_weights
      )

    context = %{
      input: input,
      portfolio: input.portfolio,
      valuation: input.valuation,
      current_strategy_weights: input.current_strategy_weights,
      profiles: input.profiles,
      market: input.market,
      policy: input.policy,
      prices: input.prices,
      as_of: input.as_of,
      snapshot: snapshot,
      inference: nil,
      eligibility: nil,
      compiled: nil,
      solution: nil,
      validation: nil,
      proposal: nil,
      decision: nil
    }

    with {:ok, facts} <-
           KnowledgeBuilder.build(
             input.portfolio,
             input.valuation,
             input.profiles,
             input.market,
             input.policy,
             snapshot
           ) do
      inference_opts = [
        snapshot_id: snapshot.id,
        now: input.as_of,
        max_iterations: Keyword.get(opts, :max_iterations, 50),
        max_facts: Keyword.get(opts, :max_facts, 5_000),
        trace_limit: Keyword.get(opts, :trace_limit, 1_000)
      ]

      inference_opts =
        Keyword.merge(inference_opts, normalize_inference_options(opts))

      rules = Keyword.get(opts, :rules, DefaultRules.rules())

      case Inference.run(facts, rules, inference_opts) do
        {:ok, inference} ->
          context = %{context | inference: inference}
          continue_after_inference(context, opts)

        {:error, reason} ->
          failed(context, {:inference_failed, reason})
      end
    end
  end

  defp continue_after_inference(context, opts) do
    eligibility = Eligibility.summarize(context.inference, context.profiles)
    context = %{context | eligibility: eligibility}
    periods_per_year = periods_per_year(context.input, opts)

    case Compiler.compile(
           context.profiles,
           eligibility,
           context.policy,
           context.snapshot,
           periods_per_year: periods_per_year,
           current_strategy_weights: context.current_strategy_weights
         ) do
      {:ok, compiled} ->
        continue_after_compile(%{context | compiled: compiled}, opts)

      {:error, {:no_eligible_candidates, details}} ->
        decision =
          Decision.no_candidates(:no_eligible_candidates, %{
            inference: context.inference,
            eligibility: %{eligibility | eligible: []},
            snapshot: context.snapshot,
            policy: context.policy
          })

        finalize(%{context | decision: decision}, "completed", nil, details)

      {:error, {:returns_unavailable, reason, details}} ->
        decision =
          Decision.no_candidates({:returns_unavailable, reason}, %{
            inference: context.inference,
            eligibility: eligibility,
            snapshot: context.snapshot,
            policy: context.policy
          })

        finalize(%{context | decision: decision}, "completed", nil, details)

      {:error, {:policy_infeasible, reason, problem}} ->
        decision =
          Decision.policy_infeasible(reason, %{
            inference: context.inference,
            eligibility: eligibility,
            snapshot: context.snapshot,
            policy: context.policy,
            problem: problem
          })

        finalize(%{context | decision: decision}, "completed", nil, reason)

      {:error, reason} ->
        failed(context, reason)
    end
  end

  defp continue_after_compile(context, opts) do
    case Solver.solve(context.compiled.problem, solver_opts(opts)) do
      {:ok, solution} ->
        continue_after_solver(%{context | solution: solution}, opts)

      {:error, reason} ->
        failed(context, {:solver_invocation, reason})
    end
  end

  defp continue_after_solver(context, opts) do
    validation =
      SolutionValidator.validate(
        context.compiled.problem,
        context.solution,
        tolerance: Keyword.get(opts, :validation_tolerance, 1.0e-6)
      )

    context = %{context | validation: validation}

    case validation do
      {:ok, validation_data} ->
        proposal =
          RebalancePlanner.build(
            context.solution,
            context.compiled.problem,
            validation_data,
            context.valuation,
            context.prices,
            context.policy,
            context.profiles,
            context.current_strategy_weights
          )

        decision =
          Decision.from_success(%{
            inference: context.inference,
            eligibility: context.eligibility,
            compiled: context.compiled,
            solution: context.solution,
            validation: validation,
            proposal: proposal,
            policy: context.policy,
            snapshot: context.snapshot
          })

        finalize(%{context | proposal: proposal, decision: decision}, "completed", nil, nil)

      {:error, validation_reason} ->
        decision =
          Decision.from_success(%{
            inference: context.inference,
            eligibility: context.eligibility,
            compiled: context.compiled,
            solution: context.solution,
            validation: validation,
            proposal: nil,
            policy: context.policy,
            snapshot: context.snapshot
          })

        finalize(%{context | decision: decision}, "completed", nil, validation_reason)
    end
  end

  defp failed(context, reason) do
    decision = Decision.failed(reason, context)
    finalize(%{context | decision: decision}, "failed", inspect(reason), reason)
  end

  defp finalize(context, status, error, details) do
    decision = attach_details(context.decision, details)

    {:ok,
     %{
       status: status,
       error: error,
       decision: decision,
       inference: context.inference,
       eligibility: context.eligibility,
       snapshot: context.snapshot,
       compiled: context.compiled,
       solution: context.solution,
       validation: context.validation,
       details: details
     }}
  end

  defp attach_details(decision, nil), do: decision

  defp attach_details(decision, details) do
    explanation =
      decision
      |> Map.get(:explanation, %{})
      |> Map.put(:diagnostics, details)

    Map.put(decision, :explanation, explanation)
  end

  defp solver_opts(opts) do
    [
      tolerance: Keyword.get(opts, :tolerance, 1.0e-8),
      max_iterations: Keyword.get(opts, :max_iterations_solver, 300),
      phase_one_iterations: Keyword.get(opts, :phase_one_iterations, 20_000),
      timeout_ms: Keyword.get(opts, :timeout_ms, 5_000)
    ]
    |> maybe_backend(opts)
  end

  defp maybe_backend(solver_opts, opts) do
    case Keyword.fetch(opts, :backend) do
      {:ok, backend} -> Keyword.put(solver_opts, :backend, backend)
      :error -> solver_opts
    end
  end

  defp periods_per_year(input, opts) do
    value =
      Keyword.get(opts, :periods_per_year) ||
        input.periods_per_year ||
        252

    case Helpers.integer(value, :periods_per_year) do
      {:ok, integer} when is_integer(integer) and integer > 0 -> integer
      _ -> 252
    end
  end

  defp normalize_inference_options(opts) do
    case Keyword.get(opts, :inference_options, []) do
      options when is_map(options) -> Map.to_list(options)
      options when is_list(options) -> options
      _ -> []
    end
  end
end
