defmodule TradingStrategyAnalyzer.PortfolioEngine do
  @moduledoc """
  Motor declarativo de gestión de portafolios.

  Este módulo es la API pública del componente. Recibe datos, los normaliza con
  adaptadores y devuelve una decisión explicable. No es una interfaz web, no
  usa Ecto y no ejecuta el DSL de estrategias.

  ## Qué entra

  Un mapa o un JSON con cuatro bloques:

  - `portfolio`: efectivo, posiciones y pesos actuales por estrategia;
  - `strategies`: catálogo de estrategias con sus resultados históricos
    (métricas, retornos o curva de equity);
  - `markets`: contexto de mercado por activo (tendencia, volatilidad, RSI,
    frescura);
  - `policy`: límites de inversión, riesgo y rebalanceo.

  ## Qué sale

  Una decisión `proposed`, `maintain`, `abstain` o `infeasible`, con pesos
  recomendados, efectivo, exposiciones, órdenes teóricas, restricciones
  activas, elegibilidad, estado del solver, explicación y trazabilidad de la
  inferencia. La respuesta de `analyze/2` es serializable a JSON.

  ## Por qué es declarativo

  - Las reglas de negocio son estructuras de datos (`Core.Rule`).
  - La inferencia es un motor genérico de encadenamiento hacia adelante.
  - La política se compila a restricciones, no a funciones imperativas.
  - El problema de optimización es un modelo neutral.
  - El solver es un puerto intercambiable.
  - La validación posterior no confía en el backend.
  - La abstención es un resultado de primera clase.

  ## Uso

      request = %{
        "portfolio" => %{...},
        "strategies" => [...],
        "markets" => [...],
        "policy" => %{...}
      }

      {:ok, response} = TradingStrategyAnalyzer.PortfolioEngine.analyze(request)

      # o directamente desde JSON:
      {:ok, response} = TradingStrategyAnalyzer.PortfolioEngine.analyze_json(json)

  Para obtener los artefactos completos:

      {:ok, response} =
        TradingStrategyAnalyzer.PortfolioEngine.analyze(request,
          include_facts: true,
          include_trace: true,
          include_problem: true
        )
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Adapters.Request
  alias TradingStrategyAnalyzer.PortfolioEngine.Analysis.Pipeline
  alias TradingStrategyAnalyzer.PortfolioEngine.{Explain, Response}

  @doc """
  Ejecuta el motor y devuelve la respuesta externa serializable.

  Opciones principales:

  - `:as_of` — fecha de corte explícita para reproducibilidad;
  - `:periods_per_year` — anualización (252 por defecto);
  - `:include_facts`, `:include_trace`, `:include_problem`, `:include_snapshot`;
  - `:rules` — conjunto de reglas declarativas (por defecto `DefaultRules`);
  - `:inference_options` — límites, predicados cerrados o predicados funcionales;
  - `:backend` — backend de solver (por defecto `ReferenceQp`);
  - `:tolerance`, `:timeout_ms`, `:max_iterations_solver`.
  """
  def analyze(request, opts \\ []) do
    with {:ok, input} <- Request.prepare(request, opts),
         {:ok, result} <- Pipeline.run(input, opts) do
      {:ok, Response.build(result, opts)}
    end
  end

  @doc "Ejecuta el motor desde un string JSON y devuelve un string JSON."
  def analyze_json(json, opts \\ []) do
    with {:ok, response} <- analyze(json, opts),
         {:ok, encoded} <- Jason.encode(response) do
      {:ok, encoded}
    end
  end

  @doc """
  Devuelve la corrida interna completa.

  Útil para pruebas, auditoría o para una capa futura que quiera persistir el
  snapshot, los hechos, el problema y la solución sin volver a ejecutar el
  motor.
  """
  def run(request, opts \\ []) do
    with {:ok, input} <- Request.prepare(request, opts) do
      Pipeline.run(input, opts)
    end
  end

  @doc "Devuelve un resumen y líneas de explicación legibles en español."
  def explain(request, opts \\ []) do
    with {:ok, result} <- run(request, opts) do
      {:ok, %{summary: Explain.summary(result), lines: Explain.lines(result)}}
    end
  end
end
