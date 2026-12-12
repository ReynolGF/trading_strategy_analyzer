defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.ConstraintsTest do
  use ExUnit.Case, async: true

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Constraints.{Compiler, Policy}
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.{Problem, Solver}
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.Solvers.ReferenceQp
  alias TradingStrategyAnalyzer.PortfolioEngine.Analysis.{SolutionValidator, StrategyProfile}

  defp profile(id, factor, exposures \\ %{"asset-1" => Decimal.new("1")}) do
    base = ~U[2026-01-01 00:00:00Z]

    series =
      for index <- 0..39 do
        value = :math.sin(index / 3.0 + factor) * 0.01 + 0.0005
        {DateTime.add(base, index, :day), Decimal.from_float(value)}
      end

    %StrategyProfile{
      id: id,
      name: "Strategy #{id}",
      version: 1,
      status: "active",
      category: :trend_following,
      supported_regimes: [:bullish, :sideways],
      max_drawdown_pct: Decimal.new("12"),
      annualized_return_pct: Decimal.new("8"),
      sharpe: Decimal.new("1"),
      volatility_pct: Decimal.new("2"),
      exposures: exposures,
      return_series: series,
      evidence_status: :complete,
      data_freshness: :fresh
    }
  end

  defp eligibility(profiles) do
    %{
      eligible:
        Enum.map(profiles, fn profile ->
          %{profile: profile, profile_id: profile.id, warnings: []}
        end),
      excluded: [],
      indeterminate: []
    }
  end

  defp policy(attrs \\ %{}) do
    {:ok, policy} =
      Policy.from_portfolio(
        %{id: "portfolio-1", base_currency: "USD"},
        nil,
        Map.merge(%{"max_invested_pct" => "100", "max_strategy_weight_pct" => "100"}, attrs)
      )

    policy
  end

  defp snapshot, do: %{id: "snapshot-test", as_of: DateTime.utc_now()}

  test "compila presupuesto, variables y matriz de covarianza" do
    profiles = [profile("a", 0.0), profile("b", 1.5)]
    compiled = Compiler.compile(profiles, eligibility(profiles), policy(), snapshot())

    assert {:ok, %{problem: problem, returns: returns}} = compiled
    assert length(problem.variables) == 3
    assert length(problem.linear) == 3
    assert length(problem.quadratic) == 3
    assert Enum.any?(problem.constraints, &(&1.id == "budget" and &1.type == :eq))
    assert returns.observations == 40
    assert :ok = Problem.validate(problem)
  end

  test "mapea pesos actuales y linealiza el coste de turnover" do
    profiles = [profile("a", 0.0), profile("b", 1.5)]

    assert {:ok, %{problem: problem}} =
             Compiler.compile(
               profiles,
               eligibility(profiles),
               policy(%{"transaction_cost_bps" => "1000"}),
               snapshot(),
               current_strategy_weights: %{"a" => 0.5, "b" => 0.5}
             )

    assert length(problem.variables) == 5
    assert Enum.count(problem.variables, &(&1.kind == :turnover)) == 2
    assert length(problem.linear) == 5
    assert length(problem.quadratic) == 5
    assert_in_delta Enum.at(problem.linear, 3), -0.1, 1.0e-9
    assert_in_delta Enum.at(problem.linear, 4), -0.1, 1.0e-9
    assert Enum.any?(problem.constraints, &(&1.id == "turnover_lower:a"))
    assert Enum.any?(problem.constraints, &(&1.id == "turnover_upper:a"))
    assert :ok = Problem.validate(problem)

    assert {:ok, solution} = Solver.solve(problem, backend: ReferenceQp)
    assert solution.status == :optimal
    assert map_size(solution.turnover) == 2
    assert {:ok, validation} = SolutionValidator.validate(problem, solution)
    assert validation.feasible
  end

  test "rechaza pesos actuales que exceden el presupuesto" do
    profiles = [profile("a", 0.0), profile("b", 1.5)]

    assert {:error, {:invalid_current_strategy_weights, {:sum_exceeds_one, _}}} =
             Compiler.compile(
               profiles,
               eligibility(profiles),
               policy(%{"transaction_cost_bps" => "10"}),
               snapshot(),
               current_strategy_weights: %{"a" => 0.7, "b" => 0.5}
             )
  end

  test "incluye límite agregado por activo" do
    profiles = [profile("a", 0.0), profile("b", 1.5)]

    compiled =
      Compiler.compile(
        profiles,
        eligibility(profiles),
        policy(%{"max_asset_exposure_pct" => "40"}),
        snapshot()
      )

    assert {:ok, %{problem: problem}} = compiled

    constraint = Enum.find(problem.constraints, &(&1.id == "asset_cap:asset-1"))
    assert constraint
    assert constraint.type == :le
    assert_in_delta constraint.rhs, 0.4, 1.0e-9
    assert Enum.take(constraint.coefficients, 2) == [1.0, 1.0]
  end

  test "detecta política inviable antes de llamar al solver" do
    profiles = [profile("a", 0.0), profile("b", 1.5)]

    assert {:error, {:policy_infeasible, details, _problem}} =
             Compiler.compile(
               profiles,
               eligibility(profiles),
               policy(%{"max_strategy_weight_pct" => "20", "max_cash_pct" => "10"}),
               snapshot()
             )

    assert details.kind == :budget_upper_bound
  end

  test "informa cuando no hay candidatas elegibles" do
    profiles = [profile("a", 0.0)]

    assert {:error, {:no_eligible_candidates, details}} =
             Compiler.compile(
               profiles,
               %{eligible: [], excluded: [], indeterminate: []},
               policy(),
               snapshot()
             )

    assert details.eligible == []
  end

  test "rechaza series con intersección insuficiente" do
    profiles = [profile("a", 0.0), profile("b", 1.5)]

    assert {:error, {:no_eligible_candidates, details}} =
             Compiler.compile(
               profiles,
               eligibility(profiles),
               policy(%{"min_observations" => "50"}),
               snapshot()
             )

    assert details.insufficient_series != []
  end
end
