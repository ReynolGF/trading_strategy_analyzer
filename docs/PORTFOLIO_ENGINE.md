# Motor declarativo de gestión de portafolios

**Proyecto:** `trading_strategy_analyzer`  
**Componente:** motor declarativo de portafolios  
**Entrega:** datos de entrada → datos de salida, sin frontend, sin base de datos y sin ejecutar el DSL de estrategias  
**Paradigma:** programación declarativa en Elixir

> Documentación formal del proyecto: [DOCUMENTACION.md](DOCUMENTACION.md).

---

## 1. Qué se entrega y qué no

Esta entrega implementa **el motor que gestiona un portafolio a partir de los
resultados de las estrategias**. No implementa el intérprete del DSL de
estrategias, el backtesting, el análisis técnico, la ejecución de órdenes, la
interfaz Phoenix LiveView ni la persistencia.

La entrada son datos ya calculados de estrategias y mercados. La salida es una
decisión de asignación de capital explicable. La implementación está contenida
íntegramente en este repositorio y no requiere módulos externos para funcionar.

```text
Entrada (datos de estrategias, mercado, cartera y política)
        │
        ▼
┌───────────────────────────────────────────────────────────────┐
│  ADAPTADORES                                                  │
│  Portfolio · Policy · Market · Strategy                        │
│  Normalizan JSON/mapas a estructuras del dominio               │
└───────────────────────────────────────────────────────────────┘
        │
        ▼
┌───────────────────────────────────────────────────────────────┐
│  NÚCLEO DECLARATIVO PURO                                      │
│  Snapshot → Hechos → Inferencia → Elegibilidad → Restricciones │
│  → QP → Solver → Validación → Rebalanceo → Decisión            │
└───────────────────────────────────────────────────────────────┘
        │
        ▼
Salida (decisión + pesos + explicación + trazabilidad)
```

### Componentes del motor

El motor se compone de las siguientes piezas:

- `Fact`: hechos tipados con identidad semántica, procedencia y evidencia.
- `Rule`: reglas como datos, con prioridad, límites y validación.
- `Inference`: encadenamiento hacia adelante hasta punto fijo.
- `DefaultRules`: conjunto versionado de reglas financieras.
- `Policy`: política de inversión validada.
- `Compiler`: política + perfiles elegibles → problema QP neutral.
- `Problem`, `Solution`, `Solver`, `ReferenceQp`: optimización sin depender de
  Phoenix ni Ecto.
- `Statistics`: alineación de retornos, media, covarianza y anualización.
- `KnowledgeBuilder`: snapshot → hechos.
- `Eligibility`: resumen explicado de elegibilidad.
- `Snapshot`: representación canónica con hash reproducible.
- `SolutionValidator`: validación independiente de la solución.
- `RebalancePlanner`: propuesta teórica de rebalanceo.
- `Decision`: decisión explicable con abstención como resultado de primera
  clase.

### Por qué los adaptadores son la frontera

El motor no consulta bases de datos, proveedores ni servicios externos.
`Adapters.Strategy` recibe los resultados ya calculados de cada estrategia y
construye `StrategyProfile`; el resto de adaptadores hace lo mismo con la
cartera, la política y el mercado. Esto mantiene el núcleo puro y permite
conectar después una base de datos, un proveedor de mercado o un generador de
señales sin tocar la lógica de decisión.

---

## 2. Mapa de módulos

```text
lib/trading_strategy_analyzer/portfolio_engine.ex
lib/trading_strategy_analyzer/portfolio_engine/
├── adapters/
│   ├── helpers.ex       # normalización de tipos y vocabulario cerrado
│   ├── request.ex       # entrada única: mapa o JSON
│   ├── portfolio.ex     # posiciones, efectivo y pesos actuales
│   ├── policy.ex        # límites de inversión
│   ├── market.ex        # contexto de mercado por activo
│   └── strategy.ex      # métricas/retornos → StrategyProfile
├── analysis/
│   ├── pipeline.ex      # orquestador puro del flujo completo
│   ├── strategy_profile.ex
│   ├── statistics.ex
│   ├── knowledge_builder.ex
│   ├── eligibility.ex
│   ├── snapshot.ex
│   ├── solution_validator.ex
│   ├── rebalance_planner.ex
│   └── decision.ex
├── core/
│   ├── fact.ex
│   ├── rule.ex
│   ├── inference.ex
│   ├── inference/result.ex
│   ├── rules/default_rules.ex
│   ├── constraints/policy.ex
│   ├── constraints/compiler.ex
│   └── optimization/
│       ├── linear_algebra.ex
│       ├── problem.ex
│       ├── solution.ex
│       ├── solver.ex
│       └── solvers/reference_qp.ex
├── response.ex          # salida serializable a JSON
├── explain.ex           # explicación legible en español
└── support/
    ├── money.ex
    └── json.ex
```

La API pública está en `TradingStrategyAnalyzer.PortfolioEngine`.

---

## 3. Qué datos entran

La entrada es un mapa Elixir o un string JSON. Tiene cuatro bloques principales
y dos opcionales.

```json
{
  "as_of": "2026-03-01T00:00:00Z",
  "portfolio": { "...": "..." },
  "strategies": ["..."],
  "markets": ["..."],
  "policy": { "...": "..." },
  "risk_profile": { "max_exposure_pct": "100" },
  "prices": { "BTCUSDT": "60000" }
}
```

El ejemplo completo y ejecutable está en
`priv/demo/portfolio_request.json`.

### 3.1. `portfolio`

Representa la cartera actual.

| Campo | Tipo | Obligatorio | Significado |
| --- | --- | --- | --- |
| `id` | string | sí | Identificador del portafolio |
| `name` | string | no | Nombre legible |
| `base_currency` | string | no | Moneda base; por defecto `USD` |
| `cash` | número/string | no | Efectivo disponible; por defecto `0` |
| `positions` | lista | no | Posiciones actuales |
| `strategy_weights` | mapa | no | Pesos actuales por estrategia |

Cada posición puede expresar su valor de dos formas:

```json
{ "asset_id": "BTCUSDT", "value": "30000", "price": "60000" }
```

o:

```json
{ "asset_id": "BTCUSDT", "quantity": "0.5", "price": "60000" }
```

El adaptador calcula `value`, `invested`, `total_value` y el peso porcentual de
cada activo. `strategy_weights` acepta porcentajes (`70`) o fracciones
(`0.7`). Si se omite, el motor informa `:no_current_strategy_mapping` y no
inventa pesos actuales.

### 3.2. `strategies`

Cada estrategia aporta su identidad, su estado y la evidencia histórica ya
calculada.

| Campo | Tipo | Significado |
| --- | --- | --- |
| `id` | string | Identificador |
| `name` | string | Nombre |
| `version` | entero/string | Versión de la estrategia |
| `status` | string | `active`, `draft`, `paused`, `archived` |
| `category` | string | `trend_following`, `momentum`, `mean_reversion`, `other` |
| `supported_regimes` | lista | Regímenes compatibles |
| `primary_asset_id` | string | Activo principal |
| `volatility_tolerance_pct` | número | Tolerancia de volatilidad |
| `exposures` | mapa | Exposición por activo, en fracción o porcentaje |
| `backtest` | mapa | Evidencia histórica |

El bloque `backtest` puede contener:

```json
{
  "id": "bt-1",
  "completed_at": "2026-02-01T00:00:00Z",
  "asset_id": "BTCUSDT",
  "asset_symbol": "BTCUSDT",
  "interval": "d1",
  "metrics": {
    "max_drawdown_pct": "12.5",
    "annualized_return_pct": "9.5",
    "sharpe": "1.1",
    "volatility_pct": "2.2"
  },
  "return_series": [
    { "date": "2026-01-01T00:00:00Z", "return": "0.005" }
  ],
  "equity_curve": [
    { "time": "2026-01-01T00:00:00Z", "value": "10000" }
  ],
  "trend_by_date": {
    "2026-01-01": "bullish"
  }
}
```

Reglas del adaptador:

- si hay `return_series`, se usa directamente;
- si no, se calcula a partir de `equity_curve`;
- el 80 % inicial es in-sample y el 20 % final es out-of-sample;
- `evidence_status` es `complete`, `partial` o `missing`;
- si no hay backtest, la estrategia queda `missing` y no participa;
- si la evidencia es parcial, la inferencia la marca `indeterminate`, no
  `excluded`.

El motor **no ejecuta** el AST ni el DSL de la estrategia. Solo consume su
resultado histórico.

### 3.3. `markets`

Contexto de mercado ya calculado por activo.

| Campo | Tipo | Significado |
| --- | --- | --- |
| `asset_id` | string | Activo |
| `symbol` | string | Símbolo |
| `trend` | string | `bullish`, `bearish`, `sideways`, `unknown` |
| `volatility` | string | `low`, `normal`, `high`, `extreme`, `unknown` |
| `realized_volatility_pct` | número | Volatilidad realizada |
| `rsi` | número | RSI |
| `data_freshness` | string | `fresh` o `stale` |
| `age_days` | entero | Antigüedad del dato |
| `observations` | entero | Número de observaciones |
| `trend_by_date` | mapa | Tendencia histórica por fecha |
| `price` | número | Último precio, si se conoce |

Si no se indica `data_freshness`, se calcula comparando `age_days` con
`policy.max_data_age_days`.

### 3.4. `policy`

Límites de inversión, en porcentaje (0–100).

| Campo | Por defecto | Uso |
| --- | --- | --- |
| `risk_aversion` | `2.0` | Aversión al riesgo λ |
| `max_strategy_weight_pct` | `50` | Peso máximo por estrategia |
| `max_asset_exposure_pct` | `50` | Exposición máxima por activo |
| `max_invested_pct` | `100` | Máximo invertido |
| `min_cash_pct` | `0` | Efectivo mínimo |
| `max_cash_pct` | `100` | Efectivo máximo |
| `max_strategy_drawdown_pct` | `60` | Drawdown duro |
| `warning_strategy_drawdown_pct` | `30` | Umbral de advertencia |
| `warning_volatility_pct` | `4.0` | Advertencia de volatilidad |
| `max_data_age_days` | `10` | Vigencia de datos |
| `min_observations` | `20` | Observaciones mínimas |
| `transaction_cost_bps` | `0` | Coste de transacción |
| `rebalance_band_pct` | `1.0` | Banda de no rebalanceo |
| `min_improvement_pct` | `0` | Mejora mínima |
| `warning_penalty_pct` | `0.25` | Penalización por advertencia |
| `asset_caps` | `%{}` | Límites por activo |

La política se valida antes de compilar restricciones. Nunca se relaja
automáticamente.

---

## 4. Flujo de pensamiento dentro del motor

### Paso 0. Adaptación

`Adapters.Request.prepare/2` normaliza la entrada y llama, en orden, a:

1. `Portfolio.load/1`: valida posiciones, calcula valuación y pesos actuales.
2. `Policy.load/3`: valida límites y crea `%Policy{}`.
3. `Market.load/4`: normaliza tendencia, volatilidad y frescura.
4. `Strategy.load/3`: convierte resultados históricos en `StrategyProfile`.

**Por qué:** el núcleo no debe conocer JSON, Ecto, proveedores ni detalles de
presentación. Los adaptadores son la única frontera de entrada.

### Paso 1. Snapshot reproducible

`Analysis.Snapshot.build/6` crea un mapa canónico con:

- fecha `as_of`;
- cartera, efectivo, valor total, pesos por estrategia y por activo;
- estrategias, métricas, exposiciones y procedencia;
- mercado;
- política;
- versiones de motor, reglas, política y solver.

El `id` es un SHA-256 de la representación canónica. Los mismos datos producen
el mismo `snapshot_id`.

**Por qué:** una decisión debe poder reproducirse y auditarse.

### Paso 2. Hechos

`Analysis.KnowledgeBuilder` traduce el snapshot a hechos tipados:

- estrategia: estado, categoría, evidencia, frescura, activo primario,
  tendencia, volatilidad, drawdown, retorno, Sharpe, tolerancia, regímenes y
  exposiciones;
- mercado: tendencia, régimen de volatilidad, frescura, volatilidad realizada y
  RSI;
- portafolio: efectivo, invertido y valor total;
- política: drawdown máximo, umbrales, efectivo mínimo, máximo invertido, peso
  máximo y exposición máxima.

**Por qué:** la inferencia solo consume conocimiento explícito. No consulta
bases de datos ni proveedores.

### Paso 3. Inferencia

`Core.Inference.run/3` aplica las reglas de `Core.Rules.DefaultRules` con
encadenamiento hacia adelante:

1. ordena reglas por prioridad;
2. evalúa condiciones sobre los hechos actuales;
3. resuelve bindings y evidencias;
4. instancia conclusiones;
5. deduplica por identidad semántica;
6. repite hasta punto fijo o límite.

Produce hechos derivados como:

- `market_regime`: `risk_on`, `fragile_bull`, `risk_off`, `weak_bear`,
  `neutral`;
- `regime_fit`: `supported` o `unfavorable`;
- `eligibility`: `eligible`, `excluded`, `indeterminate`;
- `exclusion_reason`;
- `warning`;
- `compatibility`.

**Por qué:** las reglas son datos. Cambiar un umbral o una regla no exige
reescribir el motor.

### Paso 4. Elegibilidad

`Analysis.Eligibility.summarize/2` convierte los hechos de elegibilidad en:

| Estado | Significado |
| --- | --- |
| `eligible` | Puede participar en la optimización |
| `excluded` | Excluida con motivo explícito |
| `indeterminate` | Evidencia parcial; no se afirma ni se descarta |
| `conflicted` | Hechos contradictorios |
| `undetermined` | No hay hecho de elegibilidad |

**Por qué:** nunca se descarta una estrategia en silencio. Cada exclusión tiene
una razón trazable.

### Paso 5. Restricciones

`Core.Constraints.Compiler.compile/5` separa:

- **restricciones duras:** presupuesto, peso máximo por estrategia, exposición
  agregada por activo, máximo invertido, efectivo mínimo/máximo y turnover;
- **preferencias blandas:** penalización lineal por advertencias;
- **advertencias:** no alteran la factibilidad.

Formulación:

```text
max  μᵀw − (λ/2) wᵀΣw + softᵀw − c_turnover · Σ t_i

s.a. Σ w + cash = 1
     0 ≤ w_i ≤ max_strategy_weight
     Σ_i E_{a,i} w_i ≤ cap_a
     Σ w ≤ max_invested
     min_cash ≤ cash ≤ max_cash
     t_i ≥ w_i − w_current_i
     t_i ≥ w_current_i − w_i
     t_i ≥ 0
```

**Por qué:** la política se declara como datos y se convierte en un problema
matemático neutral. El compilador no conoce ningún solver.

### Paso 6. Optimización

`Core.Optimization.Solver.solve/2` recibe el `Problem` neutral y lo envía al
backend configurado. En esta entrega el backend por defecto es `ReferenceQp`,
un solver QP convexo denso sin dependencias externas.

`Solution` normaliza estados:

- `optimal`: solución óptima demostrada;
- `feasible`: factible, sin optimalidad probada;
- `infeasible`: infactible;
- `feasibility_unknown`: no se pudo certificar factibilidad;
- `unbounded`, `timeout`, `unsupported`, `error`.

**Por qué:** el solver es un puerto intercambiable. Se puede añadir Optex/HiGHS
u otro backend sin cambiar el dominio.

### Paso 7. Validación posterior

`Analysis.SolutionValidator.validate/3` no confía en el estado del backend:

1. reconstruye el vector de variables;
2. comprueba que los valores existen y son finitos;
3. comprueba cotas;
4. comprueba restricciones lineales;
5. comprueba el presupuesto;
6. recalcula el objetivo y lo compara con el reportado.

**Por qué:** una solución solo se acepta si cumple las restricciones de forma
independiente.

### Paso 8. Rebalanceo

`Analysis.RebalancePlanner.build/8` compara la solución con la cartera actual:

- pesos objetivo y actuales por estrategia;
- delta en puntos porcentuales;
- pesos por activo y efectivo;
- acción `buy`/`sell`/`hold` según la banda;
- valor y cantidad estimados con el último precio;
- turnover y coste estimado;
- advertencias;
- `execution_allowed: false`.

**Por qué:** el motor propone, no ejecuta órdenes. La propuesta es teórica y
explícita.

### Paso 9. Decisión

`Analysis.Decision` produce:

| Estado | Cuándo |
| --- | --- |
| `proposed` | Hay solución válida y se requiere rebalanceo |
| `maintain` | Hay solución válida y se está dentro de la banda |
| `abstain` | Faltan datos, hay conflictos, el solver falla o la validación rechaza |
| `infeasible` | La política o el solver demuestran infactibilidad |

**Por qué:** abstenerse es un resultado de primera clase. No se inventan pesos
cuando no hay una asignación admisible y justificable.

### Paso 10. Respuesta

`Response.build/2` construye un mapa serializable con decisión, pesos,
explicación, elegibilidad, restricciones activas, solver, validación y resumen
de inferencia. `Explain.lines/1` añade una explicación legible en español.

---

## 5. Por qué el motor da cada respuesta

### 5.1. `proposed`

Se propone rebalanceo cuando:

- la inferencia terminó en `:complete`;
- no hay conflictos;
- hay al menos una estrategia elegible;
- el solver devolvió `:optimal` o `:feasible`;
- la validación posterior es correcta;
- algún delta supera la banda de rebalanceo.

La respuesta incluye pesos objetivo, deltas, órdenes teóricas, turnover y coste.

### 5.2. `maintain`

Se mantiene la cartera cuando hay una solución válida, pero todos los deltas
están dentro de `rebalance_band_pct`. No se generan órdenes teóricas.

### 5.3. `abstain`

Se abstiene cuando no puede justificar una asignación. Motivos típicos:

| Motivo | Significado |
| --- | --- |
| `inference_limit_reached` | La inferencia alcanzó un límite |
| `inference_conflict` | Hechos funcionales contradictorios |
| `eligibility_conflict` | Elegibilidad contradictoria |
| `solver_unsupported` | No hay backend disponible |
| `solver_feasibility_unknown` | No se pudo certificar factibilidad |
| `post_validation_failed` | La solución no pasó la validación |
| `no_eligible_candidates` | Ninguna estrategia elegible |
| `returns_unavailable` | Series insuficientes o sin intersección |
| `solver_state` | `timeout`, `error` o `unbounded` |

La respuesta incluye `abstention_reason`, la elegibilidad completa y la
explicación. No se devuelven pesos inventados.

### 5.4. `infeasible`

Se declara infactible cuando la política no admite ninguna solución:

- el presupuesto no se puede cubrir con los límites;
- el efectivo mínimo/máximo contradice el presupuesto;
- una cota de activo es incompatible con las cotas de las estrategias;
- el solver certifica infactibilidad.

La respuesta incluye el diagnóstico y, si existe, el problema QP.

### 5.5. Explicación de una exclusión

Cada estrategia conserva sus hechos y razones:

| Código | Significado |
| --- | --- |
| `inactive_status` | Estrategia en `draft`, `paused` o `archived` |
| `missing_evidence` | Sin backtest completado |
| `partial_evidence` | Evidencia incompleta → indeterminada |
| `stale_data` | Datos de mercado obsoletos |
| `drawdown_limit` | Drawdown superior al límite duro |
| `regime_fit_unfavorable` | Régimen desfavorable (advertencia) |
| `high_drawdown` | Drawdown alto (advertencia) |
| `negative_sharpe` | Sharpe negativo (advertencia) |
| `high_volatility` | Volatilidad alta (advertencia) |

Las advertencias no alteran la factibilidad, pero reducen la puntuación blanda
de la estrategia en la optimización.

### 5.6. Por qué el resultado puede ser `feasible` y no `optimal`

`ReferenceQp` devuelve `:optimal` solo cuando demuestra las condiciones KKT.
Si encuentra una solución factible pero no puede demostrar optimalidad,
devuelve `:feasible` con la advertencia `feasible_not_proven_optimal`. La
decisión sigue siendo válida, pero la respuesta lo dice explícitamente. No se
oculta la incertidumbre.

---

## 6. Qué datos salen

La respuesta de `analyze/2` es un mapa serializable a JSON.

| Campo | Significado |
| --- | --- |
| `engine` | Identificador del motor |
| `engine_version` | Versión del componente |
| `as_of` | Fecha de corte |
| `portfolio_id` | Portafolio analizado |
| `snapshot_id` | Hash reproducible de la entrada |
| `status` | `proposed`, `maintain`, `abstain` o `infeasible` |
| `optimality` | `proven`, `not_proven` o `not_applicable` |
| `abstention_reason` | Motivo estructurado, si aplica |
| `reasons` | Razones de la decisión |
| `recommended_strategy_weights` | Pesos objetivo, actuales y delta |
| `cash_pct` | Efectivo propuesto |
| `current_cash_pct` | Efectivo actual |
| `asset_exposures` | Exposición propuesta por activo |
| `theoretical_orders` | Órdenes teóricas (`buy`/`sell`/`hold`) |
| `turnover_pct` | Turnover estimado |
| `estimated_cost` | Coste estimado |
| `warnings` | Advertencias |
| `eligibility` | Estrategias elegibles, excluidas o indeterminadas |
| `active_constraints` | Restricciones activas en la solución |
| `solver` | Backend, estado, iteraciones y optimalidad |
| `out_of_sample` | Diagnóstico fuera de muestra |
| `regime_metrics` | Métricas por régimen |
| `explanation` | Formulación, supuestos, política, validación y snapshot |
| `inference` | Estado, reglas disparadas, conflictos y condiciones desconocidas |
| `readable_explanation` | Lista de frases explicativas |
| `versions` | Versiones de motor, reglas, política y solver |

Opciones de respuesta:

```elixir
PortfolioEngine.analyze(request,
  include_facts: true,
  include_trace: true,
  include_problem: true,
  include_snapshot: true
)
```

### 6.1. Ejemplo real de respuesta (resumido)

Con `priv/demo/portfolio_request.json` el motor devuelve una propuesta:

```json
{
  "status": "proposed",
  "optimality": "not_proven",
  "abstention_reason": null,
  "recommended_strategy_weights": [
    {
      "strategy_id": "strategy-momentum",
      "name": "Momentum BTC",
      "current_pct": "70.000000",
      "target_pct": "60.980680",
      "delta_pct": "-9.019320",
      "mapping_status": "mapped"
    },
    {
      "strategy_id": "strategy-reversion",
      "name": "Reversión ETH",
      "current_pct": "30.000000",
      "target_pct": "39.019320",
      "delta_pct": "9.019320",
      "mapping_status": "mapped"
    }
  ],
  "cash_pct": "0.000000",
  "turnover_pct": "9.019320",
  "estimated_cost": "9.0193200000",
  "active_constraints": [
    { "id": "budget", "type": "eq", "rhs": 1.0 },
    { "id": "turnover_upper:strategy-momentum", "type": "ge", "rhs": 0.7 },
    { "id": "turnover_lower:strategy-reversion", "type": "ge", "rhs": -0.3 }
  ],
  "solver": {
    "status": "feasible",
    "backend": "reference_qp",
    "optimality_proven": false,
    "warnings": ["feasible_not_proven_optimal"]
  },
  "readable_explanation": [
    "Se propone una nueva asignación de capital.",
    "Inferencia: estado completa; 8 reglas disparadas; 67 hechos; 0 conflictos.",
    "Validación posterior independiente: factible; el objetivo reportado coincide con el recalculado.",
    "Estrategia Momentum BTC: elegible (encaje de régimen: supported).",
    "Estrategia Reversión ETH: elegible (encaje de régimen: unfavorable)."
  ]
}
```

Lectura:

- ambas estrategias son elegibles;
- el solver encontró una solución factible;
- la solución pasó la validación independiente;
- los pesos actuales están fuera de la banda, por eso `proposed`;
- el resultado es `feasible` y no `optimal` porque el backend de referencia no
  pudo demostrar optimalidad; la respuesta lo declara en lugar de ocultarlo.

---

## 7. Cómo se ejecuta

```powershell
cd C:\Users\Reynol\Desktop\trading_strategy_analyzer
mix deps.get

# Demostración con datos reales de entrada
mix run --no-start scripts/demo_portfolio_engine.exs

# Pruebas del motor (no tocan Ecto; el alias del proyecto prepara la base de datos)
mix test test/portfolio_engine
```

El script de demostración lee `priv/demo/portfolio_request.json`, ejecuta el
motor e imprime la respuesta JSON y la explicación legible.

También se puede usar desde IEx:

```elixir
json = File.read!("priv/demo/portfolio_request.json")
{:ok, response} = TradingStrategyAnalyzer.PortfolioEngine.analyze(json)
response["status"]
```

O con un mapa:

```elixir
{:ok, response} =
  TradingStrategyAnalyzer.PortfolioEngine.analyze(%{
    "portfolio" => %{...},
    "strategies" => [...],
    "markets" => [...],
    "policy" => %{...}
  })
```

---

## 8. Cómo se extiende

### 8.1. Conectar una base de datos o un proveedor

Solo se sustituye la fuente que alimenta a los adaptadores. Por ejemplo:

- un `PortfolioAdapter` que lea de Ecto;
- un `MarketAdapter` que consulte velas y calcule tendencia/volatilidad;
- un `StrategyAdapter` que lea el último backtest completado.

El núcleo no cambia porque solo recibe `StrategyProfile`, valuación, mercado y
política.

### 8.2. Añadir reglas

Las reglas son datos. Se puede pasar un conjunto propio:

```elixir
reglas = TradingStrategyAnalyzer.PortfolioEngine.Core.Rules.DefaultRules.rules()

{:ok, response} =
  TradingStrategyAnalyzer.PortfolioEngine.analyze(request, rules: reglas)
```

También se pueden añadir opciones de inferencia:

```elixir
PortfolioEngine.analyze(request,
  rules: mis_reglas,
  inference_options: [closed_predicates: [:blocked]]
)
```

### 8.3. Añadir un solver

Implementar el `behaviour` `Core.Optimization.Solver`:

```elixir
defmodule MiSolver do
  @behaviour TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.Solver

  def capabilities, do: %{qp: true, lp: false, milp: false, available: true}
  def solve(problem, opts), do: ...
end
```

Y pasarlo:

```elixir
PortfolioEngine.analyze(request, backend: MiSolver)
```

### 8.4. Añadir persistencia, API o LiveView

El resultado de `PortfolioEngine.run/2` contiene snapshot, hechos, inferencia,
problema, solución, validación y decisión. Una capa futura puede guardarlos o
mostrarlos sin recalcular. El motor no depende de esa capa.

---

## 9. Evidencia declarativa

| Requisito | Dónde se demuestra |
| --- | --- |
| Reglas como datos | `Core.Rule`, `Core.Rules.DefaultRules` |
| Hechos tipados | `Core.Fact` |
| Motor genérico de inferencia | `Core.Inference` |
| Negación segura | `:not_fact` solo sobre predicados cerrados |
| Política como dato | `Core.Constraints.Policy` |
| Restricciones declarativas | `Core.Constraints.Compiler` |
| Modelo neutral | `Core.Optimization.Problem` |
| Solver intercambiable | `Core.Optimization.Solver` |
| Validación independiente | `Analysis.SolutionValidator` |
| Explicabilidad | `Analysis.Decision`, `Explain` |
| Reproducibilidad | `Analysis.Snapshot` |
| Abstención de primera clase | `Decision.abstain/infeasible` |
| Independencia de infraestructura | Todo el núcleo funciona sin Ecto, Phoenix ni red |

---

## 10. Límites y supuestos

- **QP convexa continua:** no MILP, MIQP, QCP ni variables enteras.
- **`ReferenceQp` es un solver de referencia:** denso y adecuado para universos
  pequeños; no sustituye un backend HiGHS verificado para producción.
- **Sin cortos, margen ni apalancamiento.**
- **Exposiciones estáticas:** cada estrategia tiene una exposición fija por
  unidad de capital.
- **Media y covarianza in-sample:** 80 % inicial; el 20 % final es diagnóstico.
- **Coste de turnover linealizado:** un bps global; no modela impacto de
  mercado ni costes por activo.
- **Sin precios obligatorios:** si falta un precio, el rebalanceo lo advierte y
  no inventa cantidades.
- **Sin persistencia:** la corrida se devuelve, no se guarda.
- **Sin frontend:** la entrega es un componente de datos.
- **Sin ejecución de órdenes:** `execution_allowed` es siempre `false`.

---

## 11. Defensa en una frase

> El proyecto demuestra programación declarativa porque la cartera no se
> gestiona con una función distinta por estrategia, sino con hechos, reglas,
> políticas, restricciones y un objetivo que motores genéricos interpretan y
> resuelven de forma determinista, explicable y reproducible.

El intérprete del DSL de estrategias, el frontend y la persistencia quedan como
siguientes pasos. Este componente ya demuestra el núcleo de gestión
declarativa: **razonar sobre resultados y asignar capital bajo reglas**.
