defmodule TradingStrategyAnalyzer.Repo do
  use Ecto.Repo,
    otp_app: :trading_strategy_analyzer,
    adapter: Ecto.Adapters.Postgres
end
