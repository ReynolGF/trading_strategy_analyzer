defmodule TradingStrategyAnalyzerWeb.PageController do
  use TradingStrategyAnalyzerWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
