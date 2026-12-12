defmodule TradingStrategyAnalyzer.PortfolioEngine.Analysis.SolutionValidator do
  @moduledoc """
  Validación independiente de la solución devuelta por el solver.

  No confía en el estado del backend: reconstruye el vector, comprueba cotas,
  presupuesto, restricciones lineales y objetivo. Si algo no cumple, la capa de
  decisión se abstiene.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.{
    LinearAlgebra,
    Problem,
    Solution
  }

  @default_tolerance 1.0e-6

  def validate(problem, solution, opts \\ [])

  def validate(%Problem{} = problem, %Solution{} = solution, opts) do
    tolerance = Keyword.get(opts, :tolerance, @default_tolerance)

    if Solution.feasible?(solution) do
      with {:ok, vector, values} <- build_vector(problem, solution),
           :ok <- validate_finite(vector),
           :ok <- validate_bounds(problem, vector, tolerance),
           :ok <- validate_constraints(problem, vector, tolerance),
           :ok <- validate_budget(vector, problem, tolerance) do
        objective = Problem.objective_value(problem, vector)

        {:ok,
         %{
           feasible: true,
           vector: vector,
           values: values,
           objective_value: objective,
           reported_objective: solution.objective_value,
           objective_matches:
             is_nil(solution.objective_value) or
               abs(objective - solution.objective_value) <=
                 max(tolerance, abs(objective) * 1.0e-6),
           tolerance: tolerance
         }}
      end
    else
      {:error, {:solver_status, solution.status}}
    end
  end

  def validate(_problem, _solution, _opts), do: {:error, :invalid_input}

  defp build_vector(problem, solution) do
    {values, missing} =
      problem.variables
      |> Enum.reduce({[], []}, fn variable, {values, missing} ->
        case fetch_value(variable, solution) do
          {:ok, value} -> {values ++ [value], missing}
          :error -> {values, [variable.id | missing]}
        end
      end)

    if missing == [] do
      {:ok, values, Map.new(Enum.zip(Enum.map(problem.variables, & &1.id), values))}
    else
      {:error, {:missing_solution_values, Enum.reverse(missing)}}
    end
  end

  defp fetch_value(%{kind: :cash}, %Solution{cash: cash}) when is_number(cash), do: {:ok, cash}

  defp fetch_value(%{kind: :strategy, id: id}, %Solution{weights: weights}) do
    case Map.fetch(weights, id) do
      {:ok, value} when is_number(value) -> {:ok, value}
      _ -> :error
    end
  end

  defp fetch_value(%{kind: :turnover, id: id}, %Solution{turnover: turnover}) do
    case Map.fetch(turnover, id) do
      {:ok, value} when is_number(value) -> {:ok, value}
      _ -> :error
    end
  end

  defp fetch_value(_, _), do: :error

  defp validate_finite(vector) do
    if LinearAlgebra.all_finite?([vector]) do
      :ok
    else
      {:error, :non_finite_solution}
    end
  end

  defp validate_bounds(problem, vector, tolerance) do
    violations =
      problem.variables
      |> Enum.zip(vector)
      |> Enum.flat_map(fn {variable, value} ->
        cond do
          value < variable.lower - tolerance ->
            [%{variable: variable.id, kind: :lower_bound, value: value, bound: variable.lower}]

          value > variable.upper + tolerance ->
            [%{variable: variable.id, kind: :upper_bound, value: value, bound: variable.upper}]

          true ->
            []
        end
      end)

    if violations == [], do: :ok, else: {:error, {:bounds_violated, violations}}
  end

  defp validate_constraints(problem, vector, tolerance) do
    violations =
      Enum.flat_map(problem.constraints, fn constraint ->
        value = LinearAlgebra.dot(constraint.coefficients, vector)

        case constraint[:type] do
          :eq ->
            if abs(value - constraint.rhs) <= tolerance do
              []
            else
              [%{constraint: constraint.id, kind: :eq, value: value, rhs: constraint.rhs}]
            end

          :le ->
            if value <= constraint.rhs + tolerance do
              []
            else
              [%{constraint: constraint.id, kind: :le, value: value, rhs: constraint.rhs}]
            end

          :ge ->
            if value >= constraint.rhs - tolerance do
              []
            else
              [%{constraint: constraint.id, kind: :ge, value: value, rhs: constraint.rhs}]
            end
        end
      end)

    if violations == [], do: :ok, else: {:error, {:constraints_violated, violations}}
  end

  defp validate_budget(vector, problem, tolerance) do
    has_budget? = Enum.any?(problem.constraints, &(&1.id == "budget"))

    if has_budget? do
      budget_indices =
        problem.variables
        |> Enum.with_index()
        |> Enum.filter(fn {variable, _index} -> variable.kind in [:strategy, :cash] end)
        |> Enum.map(fn {_variable, index} -> index end)

      budget_sum =
        budget_indices
        |> Enum.map(&Enum.at(vector, &1))
        |> Enum.sum()

      if abs(budget_sum - 1.0) <= tolerance do
        :ok
      else
        {:error, {:budget_violated, budget_sum}}
      end
    else
      :ok
    end
  end
end
