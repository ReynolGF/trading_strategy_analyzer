defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.ReferenceQpTest do
  use ExUnit.Case, async: true

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.{Problem, Solution, Solver}
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.Solvers.ReferenceQp

  defp variables(strategy_upper \\ 1.0, cash_lower \\ 0.0) do
    [
      %{id: "a", kind: :strategy, label: "A", lower: 0.0, upper: strategy_upper},
      %{id: "b", kind: :strategy, label: "B", lower: 0.0, upper: strategy_upper},
      %{id: :cash, kind: :cash, label: "Cash", lower: cash_lower, upper: 1.0}
    ]
  end

  defp problem(attrs \\ %{}) do
    base = %{
      id: "qp-test",
      sense: :maximize,
      variables: variables(),
      linear: [0.10, 0.05, 0.0],
      quadratic: [
        [0.08, 0.02, 0.0],
        [0.02, 0.18, 0.0],
        [0.0, 0.0, 0.0]
      ],
      constraints: [
        %{
          id: "budget",
          type: :eq,
          coefficients: [1.0, 1.0, 1.0],
          rhs: 1.0,
          hard: true,
          source: %{}
        }
      ]
    }

    Problem.new(Map.merge(base, attrs))
  end

  test "resuelve un QP convexo y devuelve estado óptimo" do
    assert {:ok, %Solution{} = solution} =
             Solver.solve(problem(), backend: ReferenceQp)

    assert solution.status == :optimal
    assert solution.solver.backend == "reference_qp"
    assert_in_delta Enum.sum(Map.values(solution.weights)) + solution.cash, 1.0, 1.0e-7
    assert Map.get(solution.weights, "a") > Map.get(solution.weights, "b")
  end

  test "respeta cotas de efectivo y presupuesto" do
    problem =
      problem(%{
        variables: variables(0.6, 0.4)
      })

    assert {:ok, %Solution{} = solution} = Solver.solve(problem, backend: ReferenceQp)
    assert solution.status == :optimal
    assert_in_delta solution.cash, 0.4, 1.0e-7
    assert_in_delta Enum.sum(Map.values(solution.weights)), 0.6, 1.0e-7
  end

  test "respeta un límite agregado de exposición" do
    problem =
      problem(%{
        constraints: [
          %{
            id: "budget",
            type: :eq,
            coefficients: [1.0, 1.0, 1.0],
            rhs: 1.0,
            hard: true,
            source: %{}
          },
          %{
            id: "asset_cap:asset-1",
            type: :le,
            coefficients: [1.0, 1.0, 0.0],
            rhs: 0.5,
            hard: true,
            source: %{}
          }
        ]
      })

    assert {:ok, %Solution{} = solution} = Solver.solve(problem, backend: ReferenceQp)
    assert solution.status == :optimal
    assert Enum.sum(Map.values(solution.weights)) <= 0.5 + 1.0e-7
    assert Enum.any?(solution.active_constraints, &(&1 == "asset_cap:asset-1"))
  end

  test "informa infeasible cuando las cotas no permiten el presupuesto" do
    problem =
      problem(%{
        variables: [
          %{id: "a", kind: :strategy, label: "A", lower: 0.6, upper: 1.0},
          %{id: "b", kind: :strategy, label: "B", lower: 0.6, upper: 1.0},
          %{id: :cash, kind: :cash, label: "Cash", lower: 0.0, upper: 1.0}
        ]
      })

    assert {:ok, %Solution{status: :infeasible} = solution} =
             Solver.solve(problem, backend: ReferenceQp)

    assert solution.diagnostics.certified_infeasible == true
  end

  test "no certifica infeasibilidad cuando solo falla la proyección de factibilidad" do
    problem =
      problem(%{
        constraints: [
          %{
            id: "budget",
            type: :eq,
            coefficients: [1.0, 1.0, 1.0],
            rhs: 1.0,
            hard: true,
            source: %{}
          },
          %{
            id: "contradiction_low",
            type: :le,
            coefficients: [1.0, 1.0, 0.0],
            rhs: 0.5,
            hard: true,
            source: %{}
          },
          %{
            id: "contradiction_high",
            type: :le,
            coefficients: [-1.0, -1.0, 0.0],
            rhs: -0.8,
            hard: true,
            source: %{}
          }
        ]
      })

    assert {:ok, %Solution{status: :feasibility_unknown} = solution} =
             Solver.solve(problem, backend: ReferenceQp)

    assert solution.diagnostics.certified_infeasible == false
    assert :feasibility_not_certified in solution.warnings
  end

  test "rechaza matrices de covarianza no PSD antes del solve" do
    problem =
      problem(%{
        quadratic: [
          [1.0, 2.0, 0.0],
          [2.0, 1.0, 0.0],
          [0.0, 0.0, 0.0]
        ]
      })

    assert {:error, {:invalid_problem, errors}} = Solver.solve(problem, backend: ReferenceQp)
    assert :quadratic_not_psd in errors
  end

  test "expone capacidades reales y no declara LP/MILP" do
    capabilities = ReferenceQp.capabilities()
    assert capabilities.qp == true
    assert capabilities.lp == false
    assert capabilities.milp == false
    assert Enum.any?(Solver.available_backends(), &(&1.id == ReferenceQp))
  end

  test "normaliza estados de solver" do
    assert Solution.normalize_status(:optimal) == :optimal
    assert Solution.normalize_status(:feasible) == :feasible
    assert Solution.normalize_status(:unknown) == :error
  end
end
