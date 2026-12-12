defmodule TradingStrategyAnalyzer.PortfolioEngine.Analysis.SnapshotTest do
  use ExUnit.Case, async: true

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Constraints.Policy
  alias TradingStrategyAnalyzer.PortfolioEngine.Analysis.Snapshot

  defp policy(attrs \\ %{}) do
    {:ok, policy} =
      Policy.from_portfolio(
        %{id: "portfolio-1", base_currency: "USD"},
        nil,
        attrs
      )

    policy
  end

  defp valuation do
    %{
      rows: [],
      cash: Decimal.new("1000"),
      invested: Decimal.new("0"),
      total_value: Decimal.new("1000")
    }
  end

  test "el mismo snapshot produce el mismo hash" do
    as_of = ~U[2026-12-10 12:00:00Z]
    policy = policy()

    first =
      Snapshot.build(
        %{id: "portfolio-1", base_currency: "USD"},
        valuation(),
        [],
        %{},
        policy,
        as_of: as_of
      )

    second =
      Snapshot.build(
        %{id: "portfolio-1", base_currency: "USD"},
        valuation(),
        [],
        %{},
        policy,
        as_of: as_of
      )

    assert first.id == second.id
  end

  test "un cambio de política cambia el hash" do
    as_of = ~U[2026-12-10 12:00:00Z]

    first =
      Snapshot.build(
        %{id: "portfolio-1", base_currency: "USD"},
        valuation(),
        [],
        %{},
        policy(),
        as_of: as_of
      )

    second =
      Snapshot.build(
        %{id: "portfolio-1", base_currency: "USD"},
        valuation(),
        [],
        %{},
        policy(%{"max_strategy_weight_pct" => "40"}),
        as_of: as_of
      )

    refute first.id == second.id
  end
end
