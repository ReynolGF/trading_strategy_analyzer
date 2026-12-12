defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.Solvers.ReferenceQp do
  @moduledoc """
  Solver QP convexo de referencia, sin dependencias externas.

  Implementa un método de conjunto activo primal para el problema

      max  qᵀx - 0.5 xᵀHx
      s.t. A_eq x = b_eq
           A_ineq x <= b_ineq
           lower <= x <= upper

  con `H` simétrica semidefinida positiva. No es un solver LP/MILP y no se
  presenta como tal. Devuelve `:optimal` solo si converge y las condiciones
  KKT se cumplen dentro de la tolerancia; si la fase de factibilidad no
  converge, devuelve `:feasibility_unknown` (no `:infeasible`) porque no hay
  certificado de que el problema sea infactible. Si detecta una contradicción
  lineal demostrable por cotas, devuelve `:infeasible` certificado. Si solo
  logra factibilidad sin optimalidad probada, devuelve `:feasible`; no inventa
  una asignación.

  Es un backend de referencia para desarrollo y pruebas. La interfaz permite
  sustituirlo por un backend verificado (Optex/HiGHS u otro) sin cambiar el
  modelo neutral.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.{
    LinearAlgebra,
    Problem,
    Solution
  }

  @behaviour TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.Solver

  @algorithm "primal_active_set_qp"
  @version "1.0.0"
  @default_tolerance 1.0e-8
  @default_max_iterations 300
  @default_phase_one_iterations 20_000
  @default_timeout_ms 5_000

  @impl true
  def capabilities do
    %{
      backend: "reference_qp",
      version: @version,
      algorithm: @algorithm,
      lp: false,
      qp: true,
      milp: false,
      convex_qp: true,
      integer_variables: false,
      statuses: Solution.statuses(),
      default_tolerance: @default_tolerance,
      notes:
        "QP convexo denso de referencia; no sustituye un backend HiGHS verificado para producción."
    }
  end

  @impl true
  def solve(problem, opts \\ [])

  def solve(%Problem{} = problem, opts) do
    tolerance = Keyword.get(opts, :tolerance, @default_tolerance)
    max_iterations = Keyword.get(opts, :max_iterations, @default_max_iterations)

    phase_one_iterations =
      Keyword.get(opts, :phase_one_iterations, @default_phase_one_iterations)

    timeout_ms = Keyword.get(opts, :timeout_ms, @default_timeout_ms)
    started = System.monotonic_time(:millisecond)

    with :ok <- validate_qp(problem),
         {:ok, normalized} <- normalize_objective(problem) do
      {equalities, inequalities} = build_constraints(problem)
      n = length(problem.variables)

      case certified_infeasibility(problem, equalities, inequalities, tolerance) do
        {:infeasible, diagnostics} ->
          {:ok,
           %Solution{
             status: :infeasible,
             weights: %{},
             cash: 0.0,
             objective_value: nil,
             solver: solver_metadata(tolerance, 0, diagnostics),
             warnings: [],
             diagnostics: diagnostics
           }}

        :ok ->
          case feasible_point(
                 problem,
                 equalities,
                 inequalities,
                 n,
                 tolerance,
                 phase_one_iterations,
                 started,
                 timeout_ms
               ) do
            {:ok, start, phase_one} ->
              active_set(
                problem,
                normalized,
                equalities,
                inequalities,
                start,
                phase_one,
                tolerance,
                max_iterations,
                started,
                timeout_ms
              )

            {:error, diagnostics} ->
              # La proyección no encontró un punto factible, pero no existe un
              # certificado de infactibilidad. No se etiqueta como :infeasible.
              {:ok,
               %Solution{
                 status: :feasibility_unknown,
                 weights: %{},
                 cash: 0.0,
                 objective_value: nil,
                 solver: solver_metadata(tolerance, 0, diagnostics),
                 warnings: [:feasibility_not_certified],
                 diagnostics: Map.put(diagnostics, :certified_infeasible, false)
               }}
          end
      end
    end
  end

  def solve(_problem, _opts), do: {:error, :unsupported_problem}

  defp validate_qp(%Problem{variables: variables}) do
    cond do
      Enum.any?(variables, &(&1.kind not in [:strategy, :cash, :turnover])) ->
        {:error, :unsupported_variable_kind}

      not Enum.all?(
        variables,
        &(is_number(&1.lower) and is_number(&1.upper) and &1.lower <= &1.upper)
      ) ->
        {:error, :invalid_bounds}

      true ->
        :ok
    end
  end

  defp normalize_objective(%Problem{sense: :maximize, linear: linear, quadratic: quadratic}),
    do: {:ok, %{q: linear, h: quadratic}}

  defp normalize_objective(%Problem{sense: :minimize, linear: linear, quadratic: quadratic}),
    do: {:ok, %{q: Enum.map(linear, &(-&1)), h: quadratic}}

  defp build_constraints(%Problem{} = problem) do
    {equalities, inequalities} =
      Enum.reduce(problem.constraints, {[], []}, fn constraint, {equalities, inequalities} ->
        normalized = %{
          id: constraint[:id],
          coefficients: constraint[:coefficients],
          source: constraint[:source] || %{}
        }

        case constraint[:type] do
          :eq ->
            {equalities ++ [Map.put(normalized, :rhs, constraint[:rhs])], inequalities}

          :le ->
            {equalities, inequalities ++ [Map.put(normalized, :rhs, constraint[:rhs])]}

          :ge ->
            negated =
              normalized
              |> Map.put(:coefficients, Enum.map(constraint[:coefficients], &(-&1)))
              |> Map.put(:rhs, -constraint[:rhs])

            {equalities, inequalities ++ [negated]}
        end
      end)

    bounds =
      problem.variables
      |> Enum.with_index()
      |> Enum.flat_map(fn {variable, index} ->
        lower = %{
          id: {:bound, variable.id, :lower},
          coefficients: negate_unit(index, length(problem.variables)),
          rhs: -variable.lower,
          source: %{kind: :variable_bound, variable: variable.id, bound: :lower}
        }

        upper = %{
          id: {:bound, variable.id, :upper},
          coefficients: unit(index, length(problem.variables)),
          rhs: variable.upper,
          source: %{kind: :variable_bound, variable: variable.id, bound: :upper}
        }

        [lower, upper]
      end)

    {equalities, inequalities ++ bounds}
  end

  defp unit(index, n), do: for(i <- 0..(n - 1), do: if(i == index, do: 1.0, else: 0.0))
  defp negate_unit(index, n), do: for(i <- 0..(n - 1), do: if(i == index, do: -1.0, else: 0.0))

  defp certified_infeasibility(problem, equalities, inequalities, tolerance) do
    equality_conflict =
      Enum.find_value(equalities, fn constraint ->
        {minimum, maximum} = linear_range(constraint.coefficients, problem.variables)

        cond do
          constraint.rhs < minimum - tolerance ->
            {:infeasible,
             %{
               phase: :precheck,
               certified: true,
               certified_infeasible: true,
               reason: :equality_below_minimum,
               constraint: constraint.id,
               minimum: minimum,
               rhs: constraint.rhs
             }}

          constraint.rhs > maximum + tolerance ->
            {:infeasible,
             %{
               phase: :precheck,
               certified: true,
               certified_infeasible: true,
               reason: :equality_above_maximum,
               constraint: constraint.id,
               maximum: maximum,
               rhs: constraint.rhs
             }}

          true ->
            nil
        end
      end)

    equality_conflict ||
      Enum.find_value(inequalities, fn constraint ->
        {minimum, _maximum} = linear_range(constraint.coefficients, problem.variables)

        if minimum > constraint.rhs + tolerance do
          {:infeasible,
           %{
             phase: :precheck,
             certified: true,
             certified_infeasible: true,
             reason: :inequality_below_minimum,
             constraint: constraint.id,
             minimum: minimum,
             rhs: constraint.rhs
           }}
        end
      end) || :ok
  end

  defp linear_range(coefficients, variables) do
    coefficients
    |> Enum.zip(variables)
    |> Enum.reduce({0.0, 0.0}, fn {coefficient, variable}, {minimum, maximum} ->
      if coefficient >= 0.0 do
        {minimum + coefficient * variable.lower, maximum + coefficient * variable.upper}
      else
        {minimum + coefficient * variable.upper, maximum + coefficient * variable.lower}
      end
    end)
  end

  defp feasible_point(
         problem,
         equalities,
         inequalities,
         n,
         tolerance,
         max_iterations,
         started,
         timeout_ms
       ) do
    _ = n

    x0 =
      problem.variables
      |> Enum.with_index()
      |> Enum.map(fn {variable, index} ->
        _ = index
        clamp(0.5 * (variable.lower + variable.upper), variable.lower, variable.upper)
      end)

    x0 = project_equalities(x0, equalities, tolerance)

    {x, iterations, converged?} =
      Enum.reduce_while(0..(max_iterations - 1)//1, {x0, 0, false}, fn iteration,
                                                                       {x, _count, _} ->
        if timed_out?(started, timeout_ms) do
          {:halt, {x, iteration, false}}
        else
          x = project_box(x, problem.variables)
          x = project_equalities(x, equalities, tolerance)
          x = Enum.reduce(inequalities, x, &project_inequality(&2, &1, tolerance))
          violation = max_violation(x, equalities, inequalities, problem.variables)

          if violation <= tolerance * 10 do
            {:halt, {x, iteration, true}}
          else
            {:cont, {x, iteration + 1, false}}
          end
        end
      end)

    violation = max_violation(x, equalities, inequalities, problem.variables)

    diagnostics = %{
      phase: :feasibility,
      converged: converged?,
      iterations: iterations,
      max_violation: violation,
      tolerance: tolerance,
      certified: false,
      note:
        "La fase de factibilidad usa proyecciones; si no converge se informa infeasible sin certificado mínimo."
    }

    if converged? and violation <= tolerance * 10 do
      {:ok, x, diagnostics}
    else
      if timed_out?(started, timeout_ms) do
        {:error, Map.put(diagnostics, :timed_out, true)}
      else
        {:error, diagnostics}
      end
    end
  end

  defp active_set(
         problem,
         normalized,
         equalities,
         inequalities,
         start,
         phase_one,
         tolerance,
         max_iterations,
         started,
         timeout_ms
       ) do
    working_set =
      inequalities
      |> Enum.with_index()
      |> Enum.filter(fn {constraint, _index} ->
        abs(LinearAlgebra.dot(constraint.coefficients, start) - constraint.rhs) <= tolerance * 10
      end)
      |> Enum.map(&elem(&1, 1))
      |> MapSet.new()

    do_active_set(
      problem,
      normalized,
      equalities,
      inequalities,
      start,
      working_set,
      phase_one,
      tolerance,
      max_iterations,
      0,
      started,
      timeout_ms,
      []
    )
  end

  defp do_active_set(
         problem,
         normalized,
         equalities,
         inequalities,
         x,
         working_set,
         phase_one,
         tolerance,
         max_iterations,
         iteration,
         started,
         timeout_ms,
         history
       ) do
    cond do
      iteration >= max_iterations ->
        finish(
          problem,
          x,
          equalities,
          inequalities,
          working_set,
          :timeout,
          phase_one,
          tolerance,
          iteration,
          history,
          %{reason: :max_iterations}
        )

      timed_out?(started, timeout_ms) ->
        finish(
          problem,
          x,
          equalities,
          inequalities,
          working_set,
          :timeout,
          phase_one,
          tolerance,
          iteration,
          history,
          %{reason: :timeout}
        )

      true ->
        active =
          equalities ++
            (working_set
             |> MapSet.to_list()
             |> Enum.sort()
             |> Enum.map(&Enum.at(inequalities, &1)))

        gradient = gradient(normalized.h, normalized.q, x)

        case solve_kkt(normalized.h, active, gradient, tolerance) do
          {:ok, p, lambdas} ->
            p_norm = LinearAlgebra.norm(p)
            inequality_lambdas = Enum.drop(lambdas, length(equalities))

            if p_norm <= tolerance do
              case first_negative_lambda(inequality_lambdas) do
                nil ->
                  finish(
                    problem,
                    x,
                    equalities,
                    inequalities,
                    working_set,
                    :optimal,
                    phase_one,
                    tolerance,
                    iteration,
                    history,
                    %{
                      reason: :kkt_satisfied,
                      p_norm: p_norm,
                      multipliers: lambdas
                    }
                  )

                {negative_value, position} ->
                  index = working_set |> MapSet.to_list() |> Enum.sort() |> Enum.at(position)

                  do_active_set(
                    problem,
                    normalized,
                    equalities,
                    inequalities,
                    x,
                    MapSet.delete(working_set, index),
                    phase_one,
                    tolerance,
                    max_iterations,
                    iteration + 1,
                    started,
                    timeout_ms,
                    [
                      %{
                        iteration: iteration,
                        action: :remove_constraint,
                        index: index,
                        lambda: negative_value
                      }
                      | history
                    ]
                  )
              end
            else
              {alpha, blocking} = step_length(x, p, inequalities, working_set, tolerance)

              if alpha <= tolerance do
                finish(
                  problem,
                  x,
                  equalities,
                  inequalities,
                  working_set,
                  :feasible,
                  phase_one,
                  tolerance,
                  iteration,
                  history,
                  %{reason: :degenerate_step, alpha: alpha}
                )
              else
                x = add_scaled(x, p, alpha)

                working_set =
                  if blocking && alpha < 1.0 - tolerance do
                    MapSet.put(working_set, blocking)
                  else
                    working_set
                  end

                do_active_set(
                  problem,
                  normalized,
                  equalities,
                  inequalities,
                  x,
                  working_set,
                  phase_one,
                  tolerance,
                  max_iterations,
                  iteration + 1,
                  started,
                  timeout_ms,
                  [
                    %{iteration: iteration, action: :step, alpha: alpha, blocking: blocking}
                    | history
                  ]
                )
              end
            end

          {:error, reason} ->
            finish(
              problem,
              x,
              equalities,
              inequalities,
              working_set,
              :error,
              phase_one,
              tolerance,
              iteration,
              history,
              %{reason: {:kkt_solve_failed, reason}}
            )
        end
    end
  end

  defp finish(
         problem,
         x,
         equalities,
         inequalities,
         working_set,
         status,
         phase_one,
         tolerance,
         iteration,
         history,
         diagnostics
       ) do
    violation = max_violation(x, equalities, inequalities, problem.variables)

    status =
      if status in [:optimal, :feasible] do
        if violation <= tolerance * 100, do: status, else: :error
      else
        status
      end

    weights =
      problem.variables
      |> Enum.with_index()
      |> Enum.filter(fn {variable, _index} -> variable.kind == :strategy end)
      |> Map.new(fn {variable, index} -> {variable.id, Enum.at(x, index)} end)

    cash =
      case Problem.cash_variable(problem) do
        nil -> 0.0
        variable -> Enum.at(x, Problem.variable_index(problem, variable.id))
      end

    turnover =
      problem.variables
      |> Enum.with_index()
      |> Enum.filter(fn {variable, _index} -> variable.kind == :turnover end)
      |> Map.new(fn {variable, index} -> {variable.id, Enum.at(x, index)} end)

    {active_constraints, slacks} = constraint_state(x, equalities, inequalities, tolerance)

    warnings =
      []
      |> maybe_warning(status == :feasible, :feasible_not_proven_optimal)
      |> maybe_warning(status == :timeout, :iteration_or_time_limit)
      |> maybe_warning(phase_one.converged == false, :feasibility_projection_did_not_converge)

    solution = %Solution{
      status: status,
      weights: weights,
      cash: cash,
      turnover: turnover,
      objective_value: Problem.objective_value(problem, x),
      active_constraints: active_constraints,
      slacks: slacks,
      solver: solver_metadata(tolerance, iteration, phase_one),
      warnings: warnings,
      diagnostics:
        Map.merge(diagnostics, %{
          norm: LinearAlgebra.norm(x),
          max_violation: violation,
          iterations: iteration,
          working_set: MapSet.to_list(working_set) |> Enum.sort(),
          history: Enum.reverse(history),
          vector: x
        }),
      raw: %{x: x, status: status}
    }

    {:ok, solution}
  end

  defp constraint_state(x, equalities, inequalities, tolerance) do
    eq_slacks =
      Enum.map(equalities, fn constraint ->
        {constraint.id, constraint.rhs - LinearAlgebra.dot(constraint.coefficients, x)}
      end)

    ineq_slacks =
      Enum.map(inequalities, fn constraint ->
        {constraint.id, constraint.rhs - LinearAlgebra.dot(constraint.coefficients, x)}
      end)

    active =
      Enum.map(equalities, & &1.id) ++
        (ineq_slacks
         |> Enum.filter(fn {_id, slack} -> abs(slack) <= tolerance * 100 end)
         |> Enum.map(&elem(&1, 0)))

    slacks = Map.new(eq_slacks ++ ineq_slacks)
    {active, slacks}
  end

  defp solve_kkt(h, active, gradient, tolerance) do
    n = length(h)
    m = length(active)

    kkt =
      for row <- 0..(n - 1)//1 do
        Enum.at(h, row) ++
          Enum.map(active, fn constraint -> Enum.at(constraint.coefficients, row) end)
      end ++
        for constraint <- active do
          constraint.coefficients ++ List.duplicate(0.0, m)
        end

    rhs = Enum.map(gradient, &(-&1)) ++ List.duplicate(0.0, m)

    case LinearAlgebra.solve(kkt, rhs, tolerance) do
      {:ok, solution} ->
        {:ok, Enum.take(solution, n), Enum.drop(solution, n)}

      error ->
        error
    end
  end

  defp gradient(h, q, x),
    do: LinearAlgebra.mat_vec(h, x) |> Enum.zip(q) |> Enum.map(fn {value, q} -> value - q end)

  defp step_length(x, p, inequalities, working_set, tolerance) do
    inequalities
    |> Enum.with_index()
    |> Enum.reject(fn {_constraint, index} -> MapSet.member?(working_set, index) end)
    |> Enum.reduce({1.0, nil}, fn {constraint, index}, {alpha, blocking} ->
      denominator = LinearAlgebra.dot(constraint.coefficients, p)

      if denominator > tolerance do
        current = LinearAlgebra.dot(constraint.coefficients, x)
        step = (constraint.rhs - current) / denominator
        step = max(step, 0.0)

        if step < alpha do
          {step, index}
        else
          {alpha, blocking}
        end
      else
        {alpha, blocking}
      end
    end)
  end

  defp first_negative_lambda(lambdas) do
    lambdas
    |> Enum.with_index()
    |> Enum.filter(fn {value, _index} -> value < -1.0e-7 end)
    |> Enum.min_by(fn {value, _index} -> value end, fn -> nil end)
  end

  defp project_box(x, variables) do
    x
    |> Enum.zip(variables)
    |> Enum.map(fn {value, variable} -> clamp(value, variable.lower, variable.upper) end)
  end

  defp project_equalities(x, [], _tolerance), do: x

  defp project_equalities(x, equalities, tolerance) do
    rows = Enum.map(equalities, & &1.coefficients)
    rhs = Enum.map(equalities, & &1.rhs)

    residual =
      Enum.zip(rows, rhs) |> Enum.map(fn {row, value} -> value - LinearAlgebra.dot(row, x) end)

    gram =
      for row <- rows do
        Enum.map(rows, fn other -> LinearAlgebra.dot(row, other) end)
      end

    case LinearAlgebra.solve(gram, residual, tolerance) do
      {:ok, multipliers} ->
        adjustment =
          rows
          |> Enum.zip(multipliers)
          |> Enum.reduce(List.duplicate(0.0, length(x)), fn {row, multiplier}, acc ->
            row
            |> Enum.with_index()
            |> Enum.map(fn {value, index} -> Enum.at(acc, index) + value * multiplier end)
          end)

        add_scaled(x, adjustment, 1.0)

      {:error, _} ->
        x
    end
  end

  defp project_inequality(x, constraint, tolerance) do
    value = LinearAlgebra.dot(constraint.coefficients, x)

    if value > constraint.rhs + tolerance do
      norm_squared = LinearAlgebra.dot(constraint.coefficients, constraint.coefficients)

      if norm_squared > tolerance do
        factor = (value - constraint.rhs) / norm_squared
        add_scaled(x, constraint.coefficients, -factor)
      else
        x
      end
    else
      x
    end
  end

  defp max_violation(x, equalities, inequalities, variables) do
    eq_violation =
      equalities
      |> Enum.map(fn constraint ->
        abs(LinearAlgebra.dot(constraint.coefficients, x) - constraint.rhs)
      end)
      |> Enum.max(fn -> 0.0 end)

    ineq_violation =
      inequalities
      |> Enum.map(fn constraint ->
        max(0.0, LinearAlgebra.dot(constraint.coefficients, x) - constraint.rhs)
      end)
      |> Enum.max(fn -> 0.0 end)

    bound_violation =
      x
      |> Enum.zip(variables)
      |> Enum.map(fn {value, variable} ->
        max(0.0, max(variable.lower - value, value - variable.upper))
      end)
      |> Enum.max(fn -> 0.0 end)

    max(eq_violation, max(ineq_violation, bound_violation))
  end

  defp add_scaled(x, direction, factor) do
    Enum.zip(x, direction) |> Enum.map(fn {value, delta} -> value + factor * delta end)
  end

  defp clamp(value, lower, upper), do: min(max(value, lower), upper)

  defp timed_out?(started, timeout_ms) do
    System.monotonic_time(:millisecond) - started >= timeout_ms
  end

  defp maybe_warning(warnings, true, warning), do: [warning | warnings]
  defp maybe_warning(warnings, false, _warning), do: warnings

  defp solver_metadata(tolerance, iteration, phase_one) do
    %{
      backend: "reference_qp",
      module: inspect(__MODULE__),
      version: @version,
      algorithm: @algorithm,
      capabilities: capabilities(),
      tolerance: tolerance,
      iterations: iteration,
      phase_one: phase_one
    }
  end
end
