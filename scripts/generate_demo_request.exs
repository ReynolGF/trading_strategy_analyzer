# Genera el JSON de demostración del motor declarativo de portafolio.
#
# Uso:
#   mix run --no-start scripts/generate_demo_request.exs
#
# El archivo resultante sirve como entrada de `scripts/demo_portfolio_engine.exs`
# y como ejemplo verificable en la documentación.

base = ~U[2026-01-01 00:00:00Z]

momentum_returns =
  for index <- 0..59 do
    value = :math.sin(index / 3.0) * 0.01 + 0.0005

    %{
      "date" => DateTime.add(base, index, :day) |> DateTime.to_iso8601(),
      "return" => Decimal.from_float(value) |> Decimal.to_string()
    }
  end

reversion_returns =
  for index <- 0..59 do
    value = :math.sin(index / 5.0 + 1.2) * 0.012 + 0.0004

    %{
      "date" => DateTime.add(base, index, :day) |> DateTime.to_iso8601(),
      "return" => Decimal.from_float(value) |> Decimal.to_string()
    }
  end

request = %{
  "as_of" => "2026-03-01T00:00:00Z",
  "portfolio" => %{
    "id" => "portfolio-demo",
    "name" => "Cartera de demostración",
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
    "strategy_weights" => %{
      "strategy-momentum" => "70",
      "strategy-reversion" => "30"
    }
  },
  "markets" => [
    %{
      "asset_id" => "BTCUSDT",
      "symbol" => "BTCUSDT",
      "trend" => "bullish",
      "volatility" => "normal",
      "realized_volatility_pct" => "2.2",
      "rsi" => "58",
      "data_freshness" => "fresh",
      "age_days" => 1,
      "observations" => 260
    },
    %{
      "asset_id" => "ETHUSDT",
      "symbol" => "ETHUSDT",
      "trend" => "bullish",
      "volatility" => "high",
      "realized_volatility_pct" => "3.4",
      "rsi" => "63",
      "data_freshness" => "fresh",
      "age_days" => 1,
      "observations" => 260
    }
  ],
  "strategies" => [
    %{
      "id" => "strategy-momentum",
      "name" => "Momentum BTC",
      "version" => 1,
      "status" => "active",
      "category" => "momentum",
      "supported_regimes" => ["bullish"],
      "primary_asset_id" => "BTCUSDT",
      "volatility_tolerance_pct" => "4.0",
      "exposures" => %{"BTCUSDT" => "1"},
      "backtest" => %{
        "id" => "bt-strategy-momentum",
        "completed_at" => "2026-02-01T00:00:00Z",
        "asset_id" => "BTCUSDT",
        "asset_symbol" => "BTCUSDT",
        "interval" => "d1",
        "metrics" => %{
          "max_drawdown_pct" => "12.5",
          "annualized_return_pct" => "9.5",
          "sharpe" => "1.1",
          "volatility_pct" => "2.2"
        },
        "return_series" => momentum_returns
      }
    },
    %{
      "id" => "strategy-reversion",
      "name" => "Reversión ETH",
      "version" => 1,
      "status" => "active",
      "category" => "mean_reversion",
      "supported_regimes" => ["bullish", "sideways"],
      "primary_asset_id" => "ETHUSDT",
      "volatility_tolerance_pct" => "4.5",
      "exposures" => %{"ETHUSDT" => "1"},
      "backtest" => %{
        "id" => "bt-strategy-reversion",
        "completed_at" => "2026-02-01T00:00:00Z",
        "asset_id" => "ETHUSDT",
        "asset_symbol" => "ETHUSDT",
        "interval" => "d1",
        "metrics" => %{
          "max_drawdown_pct" => "18.0",
          "annualized_return_pct" => "7.0",
          "sharpe" => "0.8",
          "volatility_pct" => "3.0"
        },
        "return_series" => reversion_returns
      }
    }
  ],
  "policy" => %{
    "risk_aversion" => "2.0",
    "max_strategy_weight_pct" => "80",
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

File.mkdir_p!("priv/demo")
File.write!("priv/demo/portfolio_request.json", Jason.encode!(request, pretty: true))
IO.puts("Escrito priv/demo/portfolio_request.json")
