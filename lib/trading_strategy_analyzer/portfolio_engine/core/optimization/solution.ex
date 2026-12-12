defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.Solution do
  @moduledoc """
  Solución normalizada de un backend de optimización.

  Los estados son los del contrato interno; cada adaptador traduce su estado
  bruto a uno de ellos. `:optimal` solo se usa cuando el backend y la
  validación posterior cumplen las tolerancias declaradas.
  """

  @statuses [
    :optimal,
    :feasible,
    :infeasible,
    :feasibility_unknown,
    :unbounded,
    :timeout,
    :unsupported,
    :error
  ]

  defstruct status: :error,
            weights: %{},
            cash: 0.0,
            turnover: %{},
            objective_value: nil,
            active_constraints: [],
            slacks: %{},
            solver: %{},
            warnings: [],
            diagnostics: %{},
            raw: nil

  @type status ::
          :optimal
          | :feasible
          | :infeasible
          | :feasibility_unknown
          | :unbounded
          | :timeout
          | :unsupported
          | :error

  @type t :: %__MODULE__{
          status: status(),
          weights: %{term() => float()},
          cash: float(),
          turnover: %{term() => float()},
          objective_value: float() | nil,
          active_constraints: [term()],
          slacks: %{term() => float()},
          solver: map(),
          warnings: [term()],
          diagnostics: map(),
          raw: term()
        }

  def statuses, do: @statuses

  def normalize_status(status) when status in @statuses, do: status
  def normalize_status(:infeasible_or_unbounded), do: :infeasible
  def normalize_status(:not_solved), do: :error
  def normalize_status(_), do: :error

  def optimal?(%__MODULE__{status: :optimal}), do: true
  def optimal?(%__MODULE__{}), do: false

  def feasible?(%__MODULE__{status: status}), do: status in [:optimal, :feasible]

  def to_map(%__MODULE__{} = solution) do
    %{
      status: solution.status,
      weights: solution.weights,
      cash: solution.cash,
      turnover: solution.turnover,
      objective_value: solution.objective_value,
      active_constraints: solution.active_constraints,
      slacks: solution.slacks,
      solver: solution.solver,
      warnings: solution.warnings,
      diagnostics: solution.diagnostics,
      raw: solution.raw
    }
  end
end
