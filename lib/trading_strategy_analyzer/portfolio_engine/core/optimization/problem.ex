defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.Problem do
  @moduledoc """
  Modelo neutral de optimización.

  Variables: asignaciones `w_i` por estrategia, una variable de efectivo y,
  opcionalmente, variables auxiliares de turnover `t_i`. Objetivo:
  `max qᵀx - 0.5 xᵀHx` (media-varianza con preferencias lineales y coste de
  turnover). Restricciones: igualdades y desigualdades lineales neutrales.

  El modelo no contiene referencia a Phoenix, Ecto, proveedores ni a la API de
  un solver. Los pesos son fracciones (`0.25` = 25 %).
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.LinearAlgebra

  @enforce_keys [:id, :variables]
  defstruct id: nil,
            sense: :maximize,
            variables: [],
            linear: [],
            quadratic: [],
            constraints: [],
            metadata: %{}

  @type t :: %__MODULE__{}

  def new(attrs) when is_map(attrs) do
    %__MODULE__{
      id:
        Map.get(attrs, :id) || "problem_" <> Integer.to_string(System.unique_integer([:positive])),
      sense: Map.get(attrs, :sense) || :maximize,
      variables: Map.get(attrs, :variables) || [],
      linear: Map.get(attrs, :linear) || [],
      quadratic: Map.get(attrs, :quadratic) || [],
      constraints: Map.get(attrs, :constraints) || [],
      metadata: Map.get(attrs, :metadata) || %{}
    }
  end

  def validate(%__MODULE__{} = problem) do
    n = length(problem.variables)

    errors =
      []
      |> validate_variables(problem.variables)
      |> validate_sense(problem.sense)
      |> validate_linear(problem.linear, n)
      |> validate_quadratic(problem.quadratic, n)
      |> validate_constraints(problem.constraints, n)

    if errors == [], do: :ok, else: {:error, {:invalid_problem, errors}}
  end

  def validate(_), do: {:error, {:invalid_problem, [:not_a_problem]}}

  def variable_index(%__MODULE__{variables: variables}, id) do
    Enum.find_index(variables, &(&1.id == id))
  end

  def strategy_variables(%__MODULE__{variables: variables}) do
    Enum.filter(variables, &(&1.kind == :strategy))
  end

  def cash_variable(%__MODULE__{variables: variables}) do
    Enum.find(variables, &(&1.kind == :cash))
  end

  def turnover_variables(%__MODULE__{variables: variables}) do
    Enum.filter(variables, &(&1.kind == :turnover))
  end

  def budget_variables(%__MODULE__{variables: variables}) do
    Enum.filter(variables, &(&1.kind in [:strategy, :cash]))
  end

  def objective_value(%__MODULE__{} = problem, vector) do
    linear = LinearAlgebra.dot(problem.linear, vector)
    quadratic = problem.quadratic |> LinearAlgebra.mat_vec(vector) |> LinearAlgebra.dot(vector)

    case problem.sense do
      :maximize -> linear - 0.5 * quadratic
      :minimize -> linear + 0.5 * quadratic
    end
  end

  @doc "Serialización neutral para auditoría."
  def to_map(%__MODULE__{} = problem) do
    %{
      id: problem.id,
      sense: problem.sense,
      variables: problem.variables,
      linear: problem.linear,
      quadratic: problem.quadratic,
      constraints: problem.constraints,
      metadata: problem.metadata
    }
  end

  defp validate_variables(errors, variables) when is_list(variables) and variables != [] do
    ids = Enum.map(variables, & &1.id)

    cond do
      length(Enum.uniq(ids)) != length(ids) ->
        errors ++ [:duplicate_variable_ids]

      Enum.any?(variables, &(not is_number(&1.lower) or not is_number(&1.upper))) ->
        errors ++ [:invalid_bounds]

      Enum.any?(variables, &(&1.lower > &1.upper)) ->
        errors ++ [:lower_greater_than_upper]

      Enum.any?(variables, &(&1.kind not in [:strategy, :cash, :turnover])) ->
        errors ++ [:invalid_variable_kind]

      Enum.any?(variables, &(&1.kind == :turnover and &1.lower < 0)) ->
        errors ++ [:invalid_turnover_bound]

      true ->
        errors
    end
  end

  defp validate_variables(errors, _variables), do: errors ++ [:variables_must_be_non_empty_list]

  defp validate_sense(errors, sense) when sense in [:maximize, :minimize], do: errors
  defp validate_sense(errors, _sense), do: errors ++ [:invalid_sense]

  defp validate_linear(errors, linear, n) do
    if is_list(linear) and length(linear) == n and Enum.all?(linear, &is_number/1) do
      errors
    else
      errors ++ [:invalid_linear_term]
    end
  end

  defp validate_quadratic(errors, quadratic, n) do
    cond do
      not is_list(quadratic) or length(quadratic) != n ->
        errors ++ [:invalid_quadratic_dimensions]

      Enum.any?(quadratic, &(not is_list(&1) or length(&1) != n)) ->
        errors ++ [:invalid_quadratic_dimensions]

      not LinearAlgebra.all_finite?(quadratic) ->
        errors ++ [:quadratic_not_finite]

      not LinearAlgebra.symmetric?(quadratic) ->
        errors ++ [:quadratic_not_symmetric]

      not LinearAlgebra.positive_semidefinite?(quadratic) ->
        errors ++ [:quadratic_not_psd]

      true ->
        errors
    end
  end

  defp validate_constraints(errors, constraints, n) when is_list(constraints) do
    Enum.reduce(constraints, errors, fn constraint, errors ->
      cond do
        not is_map(constraint) ->
          errors ++ [:invalid_constraint]

        constraint[:type] not in [:eq, :le, :ge] ->
          errors ++ [{:invalid_constraint_type, constraint[:id]}]

        not is_list(constraint[:coefficients]) or length(constraint[:coefficients]) != n ->
          errors ++ [{:invalid_constraint_dimensions, constraint[:id]}]

        not Enum.all?(constraint[:coefficients], &is_number/1) ->
          errors ++ [{:invalid_constraint_coefficients, constraint[:id]}]

        not is_number(constraint[:rhs]) ->
          errors ++ [{:invalid_constraint_rhs, constraint[:id]}]

        true ->
          errors
      end
    end)
  end

  defp validate_constraints(errors, _constraints, _n), do: errors ++ [:constraints_must_be_list]
end
