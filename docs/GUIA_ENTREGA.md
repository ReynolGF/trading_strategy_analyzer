# Guía corta de entrega

## 1. Qué se entrega

Se entrega **el motor declarativo de gestión de portafolios**: el componente que
recibe los resultados de las estrategias, el estado del portafolio, el contexto
de mercado y una política de inversión, y devuelve una asignación de capital
explicable. No se entrega frontend ni el intérprete del DSL de estrategias.

La pieza central es:

```text
lib/trading_strategy_analyzer/portfolio_engine.ex
```

## 2. Demostración en vivo (3 comandos)

```powershell
cd C:\Users\Reynol\Desktop\trading_strategy_analyzer

mix run --no-start scripts/demo_portfolio_engine.exs
mix test test/portfolio_engine
```

El primer comando lee `priv/demo/portfolio_request.json`, ejecuta el motor e
imprime:

1. la respuesta JSON;
2. la explicación legible en español;
3. el resumen de la decisión.

## 3. Explicación oral en dos minutos

> El programa recibe cuatro bloques: el portafolio actual, las estrategias con
> sus resultados históricos, el contexto de mercado y una política de
> inversión. Los adaptadores normalizan esos datos. El motor crea un snapshot
> reproducible, lo convierte en hechos, aplica reglas declarativas y deriva la
> elegibilidad de cada estrategia. Después compila la política en restricciones
> duras y preferencias blandas, construye un problema QP neutral, lo resuelve y
> valida la solución de forma independiente. Finalmente compara la solución con
> la cartera actual y devuelve una decisión explicable: proponer, mantener,
> abstenerse o declarar infactibilidad.

La idea declarativa:

> Las reglas, la política y las restricciones son datos. El motor no tiene una
> función distinta por estrategia; interpreta estructuras con un vocabulario
> cerrado.

## 4. Por qué responde cada cosa

| Respuesta | Por qué |
| --- | --- |
| `proposed` | Hay solución válida y algún delta supera la banda de rebalanceo |
| `maintain` | Hay solución válida, pero todo está dentro de la banda |
| `abstain` | Faltan datos, hay conflictos, el solver falla o la validación rechaza |
| `infeasible` | La política no admite ninguna asignación |

Si se abstiene, **no inventa pesos**. Devuelve el motivo, la elegibilidad y la
explicación. Eso es una decisión de primera clase.

## 5. Preguntas que pueden hacer

**¿Dónde está la interfaz?**  
No forma parte de esta entrega. El componente es de datos; una LiveView o API
puede consumir `PortfolioEngine.analyze/2` después.

**¿Dónde está el DSL de estrategias?**  
No forma parte de esta entrega. El motor consume resultados históricos ya
calculados; el intérprete del DSL puede añadirse en una siguiente fase y
alimentar a este mismo componente.

**¿Usa base de datos?**  
No. El núcleo es puro. Los adaptadores reciben mapas o JSON. Se puede conectar
Ecto después sin cambiar el motor.

**¿Por qué a veces dice `feasible` y no `optimal`?**  
Porque `ReferenceQp` no siempre puede demostrar optimalidad. Devuelve una
solución factible y lo declara. No se oculta la incertidumbre.

**¿Cómo se añade otra regla?**  
Se pasa un conjunto de reglas a `analyze/2` con la opción `:rules`.

**¿Cómo se cambia el solver?**  
Se implementa el `behaviour` `Core.Optimization.Solver` y se pasa con
`backend: MiSolver`.

**¿Cómo se reproduce una corrida?**  
Con el mismo `as_of`, datos, política, versiones y `snapshot_id`. El snapshot es
un hash canónico.

## 6. Qué no afirmar

- No es un bróker.
- No ejecuta órdenes reales (`execution_allowed: false`).
- No promete rentabilidad.
- No simula cortos, margen ni apalancamiento.
- No es un solver MILP/MIQP.
- No sustituye un backend de producción verificado.

## 7. Dónde está cada cosa

| Necesidad | Archivo |
| --- | --- |
| Documentación formal | `DOCUMENTACION.md` |
| Entrada y salida | `PORTFOLIO_ENGINE.md` |
| API pública | `lib/trading_strategy_analyzer/portfolio_engine.ex` |
| Adaptadores | `lib/trading_strategy_analyzer/portfolio_engine/adapters/` |
| Reglas | `lib/trading_strategy_analyzer/portfolio_engine/core/rules/default_rules.ex` |
| Inferencia | `lib/trading_strategy_analyzer/portfolio_engine/core/inference.ex` |
| Restricciones | `lib/trading_strategy_analyzer/portfolio_engine/core/constraints/compiler.ex` |
| Solver | `lib/trading_strategy_analyzer/portfolio_engine/core/optimization/` |
| Decisión | `lib/trading_strategy_analyzer/portfolio_engine/analysis/decision.ex` |
| Demo | `priv/demo/portfolio_request.json` |
