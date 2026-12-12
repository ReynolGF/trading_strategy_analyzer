defmodule TradingStrategyAnalyzer.PortfolioEngineTest do
  use ExUnit.Case, async: true

  alias TradingStrategyAnalyzer.PortfolioEngine

  @base ~U[2026-01-01 00:00:00Z]

  test "analiza una cartera y devuelve una propuesta explicable" do
    assert {:ok, response} = PortfolioEngine.analyze(request())

    assert response["status"] in ["proposed", "maintain"]
    assert response["snapshot_id"]
    assert response["inference"]["status"] == "complete"
    assert response["solver"]["status"] in ["optimal", "feasible"]
    assert length(response["recommended_strategy_weights"]) == 2
    assert response["explanation"]["formulation"]["objective"] =~ "max mu"
    assert response["readable_explanation"] != []
    assert Enum.any?(response["eligibility"], &(&1["status"] == "eligible"))
  end

  test "convierte la misma entrada desde JSON y devuelve JSON" do
    json = Jason.encode!(request())
    assert {:ok, encoded} = PortfolioEngine.analyze_json(json)
    assert is_binary(encoded)

    assert {:ok, decoded} = Jason.decode(encoded)
    assert decoded["status"] in ["proposed", "maintain"]
    assert decoded["engine"] == "portfolio_declarative_engine"
  end

  test "se abstiene si no hay estrategias candidatas" do
    request = request() |> Map.put("strategies", [])

    assert {:ok, response} = PortfolioEngine.analyze(request)
    assert response["status"] == "abstain"
    assert response["abstention_reason"] == "no_eligible_candidates"
    assert response["recommended_strategy_weights"] == []
  end

  test "marca una estrategia inactiva como excluida y conserva el motivo" do
    [active, inactive] = request()["strategies"]
    inactive = put_in(inactive, ["status"], "draft")

    request =
      request()
      |> Map.put("strategies", [active, inactive])

    assert {:ok, response} = PortfolioEngine.analyze(request)
    assert response["status"] in ["proposed", "maintain"]

    excluded = Enum.find(response["eligibility"], &(&1["profile_id"] == inactive["id"]))
    assert excluded["status"] == "excluded"
    assert Enum.any?(excluded["reasons"], &(&1["code"] == "inactive_status"))
  end

  test "devuelve infeasible cuando la política no admite presupuesto" do
    request =
      request()
      |> Map.put("policy", %{
        "max_strategy_weight_pct" => "20",
        "max_cash_pct" => "10",
        "max_invested_pct" => "100",
        "min_observations" => "20",
        "max_data_age_days" => "30"
      })

    assert {:ok, response} = PortfolioEngine.analyze(request)
    assert response["status"] == "infeasible"
    assert response["abstention_reason"]["code"] == "policy_infeasible"
    assert response["abstention_reason"]["details"]["kind"] == "budget_upper_bound"
  end

  test "expone hechos y traza cuando se solicitan" do
    assert {:ok, response} =
             PortfolioEngine.analyze(request(), include_facts: true, include_trace: true)

    assert is_list(response["facts"])
    assert is_list(response["trace"])
    assert Enum.any?(response["facts"], &(&1["predicate"] == "eligibility"))
  end

  test "mantiene la cartera cuando los deltas están dentro de la banda" do
    request =
      request()
      |> Map.put("policy", Map.put(request()["policy"], "rebalance_band_pct", "100"))

    assert {:ok, response} = PortfolioEngine.analyze(request)
    assert response["status"] == "maintain"
    assert response["theoretical_orders"] == []
  end

  test "acepta curvas de equity en lugar de series de retornos" do
    request = request()

    strategies =
      Enum.map(request["strategies"], fn strategy ->
        returns = strategy["backtest"]["return_series"]
        backtest = strategy["backtest"] |> Map.delete("return_series")
        put_in(strategy, ["backtest"], Map.put(backtest, "equity_curve", equity_curve(returns)))
      end)

    assert {:ok, response} = PortfolioEngine.analyze(Map.put(request, "strategies", strategies))
    assert response["status"] in ["proposed", "maintain"]
    assert response["inference"]["status"] == "complete"
  end

  test "devuelve una explicación legible de la decisión" do
    assert {:ok, explanation} = PortfolioEngine.explain(request())
    assert explanation.summary =~ "propone"
    assert is_list(explanation.lines)
    assert Enum.any?(explanation.lines, &String.contains?(&1, "Solver"))
    assert Enum.any?(explanation.lines, &String.contains?(&1, "Estrategia"))
  end

  defp request do
    [momentum_returns, reversion_returns] = returns()

    %{
      "as_of" => "2026-02-15T00:00:00Z",
      "portfolio" => %{
        "id" => "portfolio-demo",
        "name" => "Cartera demo",
        "base_currency" => "USD",
        "cash" => "5000",
        "positions" => [
          %{
            "asset_id" => "BTCUSDT",
            "symbol" => "BTCUSDT",
            "name" => "Bitcoin",
            "value" => "30000",
            "price" => "60000"
          },
          %{
            "asset_id" => "ETHUSDT",
            "symbol" => "ETHUSDT",
            "name" => "Ether",
            "value" => "15000",
            "price" => "3000"
          }
        ],
        "strategy_weights" => %{"strategy-momentum" => "70", "strategy-reversion" => "30"}
      },
      "markets" => [
        market("BTCUSDT", "bullish", "normal"),
        market("ETHUSDT", "bullish", "high")
      ],
      "strategies" => [
        strategy(
          "strategy-momentum",
          "Momentum BTC",
          "momentum",
          "BTCUSDT",
          momentum_returns
        ),
        strategy(
          "strategy-reversion",
          "Reversión ETH",
          "mean_reversion",
          "ETHUSDT",
          reversion_returns
        )
      ],
      "policy" => %{
        "risk_aversion" => "2.0",
        "max_strategy_weight_pct" => "100",
        "max_asset_exposure_pct" => "100",
        "max_invested_pct" => "100",
        "min_cash_pct" => "0",
        "max_cash_pct" => "100",
        "max_strategy_drawdown_pct" => "60",
        "warning_strategy_drawdown_pct" => "30",
        "warning_volatility_pct" => "6",
        "max_data_age_days" => "30",
        "min_observations" => "20",
        "transaction_cost_bps" => "10",
        "rebalance_band_pct" => "0.5"
      }
    }
  end

  defp market(asset_id, trend, volatility) do
    %{
      "asset_id" => asset_id,
      "symbol" => asset_id,
      "trend" => trend,
      "volatility" => volatility,
      "realized_volatility_pct" => "2.2",
      "rsi" => "58",
      "data_freshness" => "fresh",
      "age_days" => 1,
      "observations" => 260
    }
  end

  defp strategy(id, name, category, asset_id, returns) do
    %{
      "id" => id,
      "name" => name,
      "version" => 1,
      "status" => "active",
      "category" => category,
      "supported_regimes" => ["bullish", "sideways"],
      "primary_asset_id" => asset_id,
      "volatility_tolerance_pct" => "4.0",
      "exposures" => %{asset_id => "1"},
      "backtest" => %{
        "id" => "bt-" <> id,
        "completed_at" => "2026-02-01T00:00:00Z",
        "asset_id" => asset_id,
        "asset_symbol" => asset_id,
        "interval" => "d1",
        "metrics" => %{
          "max_drawdown_pct" => "12.5",
          "annualized_return_pct" => "9.5",
          "sharpe" => "1.1",
          "volatility_pct" => "2.2"
        },
        "return_series" => returns
      }
    }
  end

  defp returns do
    momentum =
      for index <- 0..39 do
        value = :math.sin(index / 3.0) * 0.01 + 0.0005

        %{
          "date" => DateTime.add(@base, index, :day) |> DateTime.to_iso8601(),
          "return" => Decimal.from_float(value) |> Decimal.to_string()
        }
      end

    reversion =
      for index <- 0..39 do
        value = :math.sin(index / 4.0 + 1.2) * 0.012 + 0.0004

        %{
          "date" => DateTime.add(@base, index, :day) |> DateTime.to_iso8601(),
          "return" => Decimal.from_float(value) |> Decimal.to_string()
        }
      end

    [momentum, reversion]
  end

  defp equity_curve(returns) do
    initial_date = DateTime.add(@base, -1, :day) |> DateTime.to_iso8601()

    {points, _value} =
      Enum.reduce(
        returns,
        {[%{"time" => initial_date, "value" => "10000"}], Decimal.new("10000")},
        fn entry, {points, value} ->
          return = Decimal.new(entry["return"])
          next = Decimal.add(value, Decimal.mult(value, return))

          {points ++ [%{"time" => entry["date"], "value" => Decimal.to_string(next)}], next}
        end
      )

    points
  end
end
