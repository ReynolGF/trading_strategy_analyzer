# Ejecuta el motor declarativo con el JSON de demostración.
#
# Uso:
#   mix run --no-start scripts/demo_portfolio_engine.exs
#
# También se puede ejecutar con otra entrada:
#   PORTFOLIO_REQUEST=priv/demo/otro.json mix run --no-start scripts/demo_portfolio_engine.exs

alias TradingStrategyAnalyzer.PortfolioEngine

path = System.get_env("PORTFOLIO_REQUEST", "priv/demo/portfolio_request.json")

case PortfolioEngine.run(File.read!(path), include_trace: true) do
  {:ok, result} ->
    {:ok, response} = PortfolioEngine.analyze(File.read!(path))

    IO.puts("\n=== RESPUESTA DEL MOTOR ===")
    IO.puts(Jason.encode!(response, pretty: true))

    IO.puts("\n=== EXPLICACIÓN LEGIBLE ===")

    Enum.each(TradingStrategyAnalyzer.PortfolioEngine.Explain.lines(result), fn line ->
      IO.puts("* " <> line)
    end)

    summary = TradingStrategyAnalyzer.PortfolioEngine.Explain.summary(result)
    IO.puts("\nResumen: " <> summary)

  {:error, reason} ->
    IO.puts(:stderr, "Error: " <> inspect(reason))
    System.halt(1)
end
