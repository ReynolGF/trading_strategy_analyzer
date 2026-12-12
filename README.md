# Trading Strategy Analyzer — motor declarativo de portafolios

Este repositorio contiene la entrega del **motor declarativo de gestión de
portafolios**: el componente que recibe los resultados de las estrategias, el
estado del portafolio, el contexto de mercado y una política de inversión, y
devuelve una **asignación de capital explicable**.

No incluye frontend, base de datos, ejecución de órdenes ni el intérprete del
DSL de estrategias. Es un componente de datos puro, con adaptadores de entrada
preparados para conectar después el resto del sistema. La implementación está
contenida íntegramente en este repositorio.

## Documentación principal

- **[DOCUMENTACION.md](docs/DOCUMENTACION.md)** — documentación formal del proyecto:
  objetivos, arquitectura, especificación de entrada/salida, flujo, pruebas,
  límites y trabajo futuro.
- **[PORTFOLIO_ENGINE.md](docs/PORTFOLIO_ENGINE.md)** — guía técnica detallada: qué
  datos entran, cómo piensa el motor por dentro, por qué da cada respuesta y
  cómo extenderlo.
- **[GUIA_ENTREGA.md](docs/GUIA_ENTREGA.md)** — guion corto para demostrar y
  defender la entrega.
- `priv/demo/portfolio_request.json` — entrada de demostración completa.
- `lib/trading_strategy_analyzer/portfolio_engine/` — implementación.

## Inicio rápido

```powershell
cd C:\Users\Reynol\Desktop\trading_strategy_analyzer
mix deps.get

# Datos de entrada -> decisión + explicación
mix run --no-start scripts/demo_portfolio_engine.exs

# Pruebas del motor (no tocan Ecto; el alias del proyecto prepara la base de datos)
mix test test/portfolio_engine
```

## Uso desde Elixir

```elixir
alias TradingStrategyAnalyzer.PortfolioEngine

json = File.read!("priv/demo/portfolio_request.json")

{:ok, response} = PortfolioEngine.analyze(json)

response["status"]
#=> "proposed"

response["recommended_strategy_weights"]
#=> [...] pesos objetivo, actuales y delta

response["readable_explanation"]
#=> [...] explicación legible
```

Para obtener los artefactos completos:

```elixir
{:ok, response} =
  PortfolioEngine.analyze(json,
    include_facts: true,
    include_trace: true,
    include_problem: true
  )
```

## Estructura

```text
lib/trading_strategy_analyzer/portfolio_engine.ex   API pública
lib/trading_strategy_analyzer/portfolio_engine/
├── adapters/     entrada: portafolio, política, mercado, estrategias
├── core/         hechos, reglas, inferencia, restricciones, QP y solver
├── analysis/     snapshot, elegibilidad, validación, rebalanceo y decisión
├── response.ex   salida JSON
└── explain.ex    explicación legible
```

La base Phoenix del repositorio queda disponible para conectar más adelante la
interfaz, la persistencia y el intérprete del DSL de estrategias.

## Uso de inteligencia artificial en el desarrollo

Este proyecto se desarrolló bajo un modelo de **autoría humana con asistencia
de IA controlada**. La concepción del sistema, la definición del problema, el
alcance, la arquitectura, el modelo declarativo, la selección de reglas y
restricciones, los criterios de aceptación y la validación final fueron
definidos y supervisados por el autor del proyecto.

La IA se utilizó como una herramienta técnica de apoyo para:

- generar código a partir de las especificaciones e indicaciones del autor;
- proponer alternativas de implementación;
- redactar borradores de documentación y comentarios;
- generar casos de prueba y revisiones de consistencia;
- ayudar a detectar errores de compilación, formato o integración.

La IA **no tomó decisiones autónomas sobre el dominio**, no definió el alcance
del proyecto, no eligió la arquitectura, no estableció las reglas de negocio ni
sustituyó el criterio del autor. Cada propuesta fue revisada, aceptada,
corregida o descartada por el autor humano.

| Área | Responsabilidad |
| --- | --- |
| Definición del problema y alcance | Autor humano |
| Diseño del sistema y arquitectura | Autor humano |
| Modelo declarativo, reglas y restricciones | Autor humano |
| Criterios de aceptación y validación | Autor humano |
| Generación y refactorización de código | Asistente de IA bajo instrucciones |
| Borradores de documentación y pruebas | Asistente de IA bajo instrucciones |
| Revisión, integración y aprobación final | Autor humano |

El código generado con asistencia de IA fue compilado, probado y validado con la
suite del proyecto antes de considerarse terminado. La responsabilidad final
sobre el diseño, el contenido y la entrega recae en el autor humano.

La IA funcionó como un **generador de código y asistente técnico bajo
dirección**, no como un agente autónomo ni como el diseñador del sistema.

---

**Alumno:** Reynol Gómez Franco  
**Curso:** 3er año de Ciencias de la Computación  
**Universidad:** Universidad de La Habana  
**Asignatura:** Programación Declarativa
