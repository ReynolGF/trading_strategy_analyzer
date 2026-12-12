# Motor declarativo de gestión de portafolios

## Documentación formal del proyecto

| Campo | Valor |
| --- | --- |
| **Proyecto** | Trading Strategy Analyzer |
| **Componente** | Motor declarativo de gestión de portafolios |
| **Versión del documento** | 1.0 |
| **Versión del componente** | 1.0.0 |
| **Fecha** | 11 de diciembre de 2026 |
| **Autor** | Reynol Gómez Franco |
| **Curso** | 3er año de Ciencias de la Computación |
| **Universidad** | Universidad de La Habana |
| **Asignatura** | Programación Declarativa |
| **Lenguaje** | Elixir |
| **Framework anfitrión** | Phoenix |
| **Paradigma rector** | Programación declarativa |
| **Estado** | Entrega funcional verificada |
| **Persistencia** | No requerida por el núcleo |
| **Interfaz web** | No incluida en esta entrega |

---

## Resumen ejecutivo

El presente proyecto implementa un **motor declarativo de gestión de
portafolios** escrito en Elixir. El componente recibe el estado actual de una
cartera, los resultados históricos de un conjunto de estrategias, el contexto de
mercado y una política de inversión; a partir de esos datos construye una
decisión de asignación de capital explicable.

El motor no ejecuta el DSL de estrategias, no consulta bases de datos, no
depende de Phoenix y no envía órdenes al mercado. Su función es **razonar sobre
resultados ya calculados** y responder una pregunta concreta:

> Dadas las evidencias históricas, las estrategias disponibles, el estado actual
> del portafolio y una política de inversión, ¿qué composición es admisible y
> conveniente, bajo qué límites y por qué?

Para responderla, el sistema combina dos técnicas complementarias:

1. **Inferencia lógica con encadenamiento hacia adelante**, para derivar
   regímenes de mercado, compatibilidad, elegibilidad y advertencias.
2. **Optimización cuadrática convexa**, para encontrar una asignación de capital
   que maximice un objetivo de media-varianza bajo restricciones declaradas.

El resultado puede ser `proposed`, `maintain`, `abstain` o `infeasible`. La
abstención es un resultado de primera clase: si no existen datos suficientes o
no hay una solución admisible, el motor no inventa pesos y explica el motivo.

La implementación demuestra programación declarativa de forma verificable:
hechos, reglas, políticas, restricciones, objetivos y estados del solver son
estructuras de datos interpretadas por motores genéricos. La lógica de negocio
no está repartida en funciones imperativas distintas para cada estrategia.

**Palabras clave:** programación declarativa, Elixir, portafolios, inferencia,
reglas, restricciones, optimización QP, explicabilidad, abstención.

---

## Índice

1. Introducción
2. Objetivos
3. Justificación
4. Alcance y límites
5. Marco teórico: programación declarativa
6. Arquitectura del sistema
7. Especificación de entrada
8. Pipeline de procesamiento
9. Motor de inferencia
10. Elegibilidad y hechos
11. Política y restricciones
12. Optimización
13. Validación posterior
14. Rebalanceo y decisión
15. Especificación de salida
16. Adaptadores y extensibilidad
17. Seguridad, trazabilidad y reproducibilidad
18. Pruebas y verificación
19. Operación y demostración
20. Resultados de la corrida de ejemplo
21. Limitaciones y supuestos
22. Trabajo futuro
23. Conclusiones
24. Glosario
25. Anexos

---

## 1. Introducción

### 1.1. Contexto

La gestión de portafolios requiere tomar decisiones con información incompleta:
los resultados históricos de una estrategia no garantizan su comportamiento
futuro, el régimen de mercado cambia y las restricciones de riesgo limitan la
asignación posible. En este contexto, una decisión debe ser:

- **admisible:** que cumpla las restricciones de la política;
- **conveniente:** que responda a un objetivo explícito;
- **explicable:** que permita entender por qué se propone;
- **reproducible:** que pueda repetirse con los mismos datos y versiones;
- **prudente:** que se abstenga cuando no haya fundamento suficiente.

El proyecto aborda estas exigencias mediante un motor declarativo que separa la
descripción del problema de su resolución.

### 1.2. Problema

El problema central es transformar un conjunto heterogéneo de datos financieros
en una decisión de asignación de capital que pueda justificarse. Los datos de
entrada incluyen:

- posiciones, efectivo y pesos actuales del portafolio;
- estrategias con métricas históricas y series de retornos;
- tendencia, volatilidad y frescura de los datos de mercado;
- límites de inversión, riesgo, costes y rebalanceo.

La salida no debe ser únicamente una lista de pesos. Debe incluir el estado de la
decisión, las razones, la elegibilidad de cada estrategia, las restricciones
activas, el estado del solver, la validación y los supuestos.

### 1.3. Enfoque

El proyecto implementa un **componente de datos** con una API pública:

```elixir
TradingStrategyAnalyzer.PortfolioEngine.analyze(request, opts)
```

El componente está diseñado para ser independiente de la interfaz y de la
persistencia. Una API HTTP, una LiveView o un proceso asíncrono pueden
consumirlo posteriormente sin modificar el núcleo.

---

## 2. Objetivos

### 2.1. Objetivo general

Diseñar e implementar un motor declarativo que, a partir de los resultados de
un conjunto de estrategias de inversión, el estado de un portafolio, el contexto
de mercado y una política de inversión, produzca una decisión de asignación de
capital explicable, determinista y reproducible.

### 2.2. Objetivos específicos

1. Representar el conocimiento financiero mediante hechos tipados.
2. Representar las reglas de negocio como datos, no como código imperativo.
3. Implementar un motor genérico de inferencia con encadenamiento hacia
   adelante.
4. Derivar la elegibilidad de cada estrategia con motivos y evidencias.
5. Representar la política de inversión como datos validables.
6. Compilar la política y la elegibilidad en un problema de optimización
   neutral.
7. Resolver el problema con un backend intercambiable.
8. Validar la solución de forma independiente al solver.
9. Construir una propuesta de rebalanceo teórica y explicable.
10. Producir una respuesta serializable con decisión, pesos y explicación.
11. Verificar el comportamiento con pruebas automatizadas.
12. Documentar la entrada, el flujo interno y la justificación de cada
    respuesta.

### 2.3. Criterios de aceptación

- [x] El motor acepta mapas Elixir y JSON.
- [x] Los adaptadores validan y normalizan la entrada.
- [x] El snapshot es reproducible mediante un hash canónico.
- [x] La inferencia termina en punto fijo o reporta un límite.
- [x] La elegibilidad distingue `eligible`, `excluded`, `indeterminate`,
      `conflicted` y `undetermined`.
- [x] La política se valida antes de compilar restricciones.
- [x] El problema de optimización es neutral e independiente del solver.
- [x] La solución se valida de forma independiente.
- [x] La decisión puede ser `proposed`, `maintain`, `abstain` o `infeasible`.
- [x] La respuesta incluye explicación y trazabilidad.
- [x] La suite de pruebas pasa sin errores.
- [x] La documentación describe entrada, flujo y salida.

---

## 3. Justificación

### 3.1. Por qué programación declarativa

La programación declarativa describe **qué propiedades debe cumplir un
resultado**, dejando que un motor genérico determine cómo obtenerlo. En este
dominio, las reglas cambian con frecuencia: un límite de drawdown, una categoría
de estrategia, una banda de rebalanceo o un umbral de volatilidad. Si cada
cambio exigiera reescribir una función, el sistema sería frágil y difícil de
auditar.

Con el enfoque declarativo:

- una regla es una estructura de datos;
- una política es un mapa validable;
- una restricción es una declaración matemática;
- un objetivo es una función explícita;
- el solver es un puerto intercambiable;
- la decisión conserva la traza de lo ocurrido.

### 3.2. Por qué Elixir

Elixir aporta las herramientas necesarias para implementar el paradigma:

- funciones puras e inmutabilidad;
- pattern matching para describir formas del dominio;
- composición mediante pipelines;
- estructuras de datos persistentes;
- `Decimal` para precisión financiera;
- `behaviour` para contratos de solver y adaptadores;
- pruebas concurrentes sin estado compartido.

El núcleo del motor no depende de Phoenix, Ecto, Oban ni PostgreSQL. Estas
tecnologías pueden rodearlo, pero no condicionan su lógica.

### 3.3. Por qué separar adaptadores y núcleo

Los datos externos pueden provenir de JSON, una base de datos, un proveedor de
mercado o una API. Si el núcleo conociera esas fuentes, quedaría acoplado a
ellas. Los adaptadores concentran la normalización y validación; el núcleo
recibe estructuras estables y puede probarse de forma aislada.

---

## 4. Alcance y límites

### 4.1. Incluido

- Adaptadores de entrada para portafolio, política, mercado y estrategias.
- Snapshot reproducible.
- Hechos tipados y reglas declarativas.
- Inferencia con trazas, conflictos y condiciones desconocidas.
- Elegibilidad explicada.
- Política de inversión validada.
- Compilación de restricciones duras y preferencias blandas.
- Problema QP neutral.
- Solver de referencia `ReferenceQp`.
- Validación posterior independiente.
- Propuesta teórica de rebalanceo.
- Decisión explicable.
- Respuesta JSON.
- Pruebas automatizadas.
- Documentación técnica y formal.

### 4.2. No incluido en esta entrega

- Intérprete del DSL de estrategias.
- Cálculo de indicadores técnicos.
- Backtesting.
- Sincronización de datos de mercado.
- Persistencia en base de datos.
- Interfaz Phoenix LiveView.
- Ejecución real o simulada de órdenes.
- Envío de operaciones a un bróker.
- Gestión de usuarios o autenticación.

Estos elementos pueden incorporarse en fases posteriores sin modificar el
núcleo de decisión.

### 4.3. Límites conceptuales

- La optimización es **QP convexa continua**; no se formulan MILP, MIQP, QCP ni
  variables enteras.
- No se modelan cortos, margen ni apalancamiento.
- Las exposiciones por estrategia son estáticas por unidad de capital.
- La media y la covarianza se estiman con el 80 % inicial de la serie.
- El 20 % final se reserva para diagnóstico fuera de muestra.
- El coste de turnover es lineal y global; no modela impacto de mercado.
- `ReferenceQp` es un solver de referencia, no un backend de producción.
- La propuesta de rebalanceo es teórica: `execution_allowed` es siempre `false`.
- El motor no emite asesoramiento financiero ni garantiza rentabilidad.

---

## 5. Marco teórico: programación declarativa

### 5.1. Declarativo frente a imperativo

Un enfoque imperativo para este problema escribiría una función distinta por
estrategia o por política:

```elixir
def asignar_momentum(cartera) do
  # condiciones y cálculos específicos
end

def asignar_reversion(cartera) do
  # otra función distinta
end
```

El enfoque declarativo usado en este proyecto describe los datos y deja que un
motor genérico los interprete:

```elixir
%Rule{
  id: :eligible_supported_regime,
  conditions:
    {:all,
     [
       {:fact, {:strategy, {:var, :strategy_id}}, :status, :active},
       {:fact, {:strategy, {:var, :strategy_id}}, :evidence_status, :complete},
       {:fact, {:strategy, {:var, :strategy_id}}, :regime_fit, :supported}
     ]},
  conclusions: [
    {:assert, {:strategy, {:var, :strategy_id}}, :eligibility, :eligible}
  ]
}
```

La regla es un valor. El motor no sabe qué es "momentum" ni "reversión"; solo
sabe unificar patrones, evaluar condiciones y añadir conclusiones.

### 5.2. Artefactos declarativos del proyecto

| Artefacto | Representación | Intérprete | Resultado |
| --- | --- | --- | --- |
| Hecho | `%Fact{}` | `Inference` | Conocimiento derivado |
| Regla | `%Rule{}` | `Inference` | Nuevos hechos |
| Política | `%Policy{}` | `Compiler` | Restricciones |
| Problema | `%Problem{}` | `Solver` | Solución |
| Solución | `%Solution{}` | `SolutionValidator` | Validación |
| Decisión | Mapa estructurado | `Decision` | Explicación |

### 5.3. Técnicas declarativas utilizadas

- Funciones puras en el dominio.
- Inmutabilidad y transformación funcional.
- Pattern matching para formas del dominio.
- Composición mediante `with` y pipelines.
- `Enum.reduce`, `Enum.map`, `Enum.filter` y `Enum.chunk_every`.
- Estructuras de datos para reglas, hechos y restricciones.
- `behaviour` para el puerto de solver.
- Ausencia de `Code.eval_string/3` sobre entradas del usuario.
- Vocabulario cerrado para condiciones, operadores y estados.

### 5.4. Límites imperativos

No todo puede ser puro. Los efectos se concentran en las fronteras:

| Frontera | Ubicación | Motivo |
| --- | --- | --- |
| Entrada | Adaptadores | Normalización y validación |
| Tiempo | `as_of` explícito | Reproducibilidad |
| Solver | Backend numérico | Cálculo externo al dominio |
| Persistencia | Futura capa de aplicación | No forma parte de esta entrega |
| Interfaz | Futura API o LiveView | No forma parte de esta entrega |

El núcleo de decisión permanece puro y testeable.

---

## 6. Arquitectura del sistema

### 6.1. Vista general

```text
┌──────────────────────────────────────────────────────────────┐
│ Entrada: JSON o mapa Elixir                                  │
│ portfolio · strategies · markets · policy                    │
└──────────────────────────────────────────────────────────────┘
                            │
                            ▼
┌──────────────────────────────────────────────────────────────┐
│ Adaptadores                                                  │
│ Portfolio · Policy · Market · Strategy                        │
└──────────────────────────────────────────────────────────────┘
                            │
                            ▼
┌──────────────────────────────────────────────────────────────┐
│ Núcleo declarativo puro                                      │
│ Snapshot → Hechos → Inferencia → Elegibilidad → Restricciones │
│ → QP → Solver → Validación → Rebalanceo → Decisión            │
└──────────────────────────────────────────────────────────────┘
                            │
                            ▼
┌──────────────────────────────────────────────────────────────┐
│ Salida: decisión explicable serializable                      │
│ pesos · efectivo · órdenes teóricas · razones · trazabilidad  │
└──────────────────────────────────────────────────────────────┘
```

### 6.2. Capas

| Capa | Responsabilidad | Dependencias |
| --- | --- | --- |
| Adaptadores | Normalizar y validar datos externos | Helpers, dominio |
| Dominio declarativo | Hechos, reglas, inferencia, restricciones, QP | Decimal, álgebra |
| Análisis | Snapshot, elegibilidad, validación, rebalanceo, decisión | Dominio |
| API pública | Orquestar adaptadores y pipeline | Adaptadores, análisis |
| Respuesta | Serializar y explicar | Análisis |

### 6.3. Estructura de módulos

```text
lib/trading_strategy_analyzer/portfolio_engine.ex
lib/trading_strategy_analyzer/portfolio_engine/
├── adapters/
│   ├── helpers.ex
│   ├── request.ex
│   ├── portfolio.ex
│   ├── policy.ex
│   ├── market.ex
│   └── strategy.ex
├── analysis/
│   ├── pipeline.ex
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
├── response.ex
├── explain.ex
└── support/
    ├── money.ex
    └── json.ex
```

### 6.4. Principios de diseño

1. El dominio no conoce Phoenix, Ecto ni LiveView.
2. Los adaptadores son la única frontera de entrada.
3. Las reglas de negocio son datos.
4. El solver es un puerto intercambiable.
5. La validación no confía en el estado del backend.
6. La abstención es una respuesta válida.
7. La interfaz, si existe en el futuro, solo orquesta.
8. Los cálculos financieros usan `Decimal`.
9. No se ejecuta código arbitrario del usuario.
10. La corrida conserva versiones y snapshot reproducible.

---

## 7. Especificación de entrada

### 7.1. Estructura general

```json
{
  "as_of": "2026-03-01T00:00:00Z",
  "portfolio": {},
  "strategies": [],
  "markets": [],
  "policy": {},
  "risk_profile": {},
  "prices": {},
  "options": {}
}
```

| Campo | Obligatorio | Descripción |
| --- | --- | --- |
| `as_of` | no | Fecha de corte para reproducibilidad |
| `portfolio` | sí | Estado actual de la cartera |
| `strategies` | sí | Estrategias y evidencia histórica |
| `markets` | no | Contexto de mercado por activo |
| `policy` | no | Límites de inversión |
| `risk_profile` | no | Perfil con `max_exposure_pct` |
| `prices` | no | Precios explícitos por activo |
| `options` | no | Opciones de análisis |

La entrada completa de ejemplo está en
`priv/demo/portfolio_request.json`.

### 7.2. Portafolio

```json
{
  "id": "portfolio-demo",
  "name": "Cartera de demostración",
  "base_currency": "USD",
  "cash": "5000",
  "positions": [
    {
      "asset_id": "BTCUSDT",
      "symbol": "BTCUSDT",
      "name": "Bitcoin",
      "value": "30000",
      "price": "60000"
    }
  ],
  "strategy_weights": {
    "strategy-momentum": "70",
    "strategy-reversion": "30"
  }
}
```

Cada posición puede usar `value` o `quantity * price`. El adaptador calcula el
valor total, el invertido y el peso de cada activo. Los pesos por estrategia
pueden expresarse en porcentaje o en fracción; si se omiten, no se infiere un
mapeo actual.

### 7.3. Estrategias

```json
{
  "id": "strategy-momentum",
  "name": "Momentum BTC",
  "version": 1,
  "status": "active",
  "category": "momentum",
  "supported_regimes": ["bullish"],
  "primary_asset_id": "BTCUSDT",
  "volatility_tolerance_pct": "4.0",
  "exposures": {"BTCUSDT": "1"},
  "backtest": {
    "id": "bt-strategy-momentum",
    "completed_at": "2026-02-01T00:00:00Z",
    "asset_id": "BTCUSDT",
    "metrics": {
      "max_drawdown_pct": "12.5",
      "annualized_return_pct": "9.5",
      "sharpe": "1.1",
      "volatility_pct": "2.2"
    },
    "return_series": [
      {"date": "2026-01-01T00:00:00Z", "return": "0.005"}
    ]
  }
}
```

El adaptador acepta `return_series` o `equity_curve`. Si recibe una curva de
equity, calcula los retornos. La evidencia se clasifica como:

| Estado | Condición |
| --- | --- |
| `complete` | Hay métricas, serie suficiente, mercado y regímenes |
| `partial` | Falta evidencia, hay pocas observaciones o mercado desconocido |
| `missing` | No hay backtest |

La estrategia con evidencia `missing` no participa. La evidencia `partial` se
trata como indeterminada, no como exclusión.

### 7.4. Mercado

```json
{
  "asset_id": "BTCUSDT",
  "symbol": "BTCUSDT",
  "trend": "bullish",
  "volatility": "normal",
  "realized_volatility_pct": "2.2",
  "rsi": "58",
  "data_freshness": "fresh",
  "age_days": 1,
  "observations": 260,
  "price": "60000"
}
```

La frescura puede indicarse explícitamente o calcularse comparando `age_days`
con `policy.max_data_age_days`.

### 7.5. Política

| Campo | Por defecto | Descripción |
| --- | --- | --- |
| `risk_aversion` | `2.0` | Aversión al riesgo λ |
| `max_strategy_weight_pct` | `50` | Peso máximo por estrategia |
| `max_asset_exposure_pct` | `50` | Exposición máxima por activo |
| `max_invested_pct` | `100` | Máximo invertido |
| `min_cash_pct` | `0` | Efectivo mínimo |
| `max_cash_pct` | `100` | Efectivo máximo |
| `max_strategy_drawdown_pct` | `60` | Drawdown máximo duro |
| `warning_strategy_drawdown_pct` | `30` | Umbral de advertencia |
| `warning_volatility_pct` | `4.0` | Advertencia de volatilidad |
| `max_data_age_days` | `10` | Vigencia de datos |
| `min_observations` | `20` | Observaciones mínimas |
| `transaction_cost_bps` | `0` | Coste de transacción |
| `rebalance_band_pct` | `1.0` | Banda de no rebalanceo |
| `min_improvement_pct` | `0` | Mejora mínima |
| `warning_penalty_pct` | `0.25` | Penalización por advertencia |
| `asset_caps` | `%{}` | Límites por activo |

La política se valida antes de compilar restricciones y nunca se relaja
automáticamente.

### 7.6. Reglas de adaptación

- Los números externos se convierten a `Decimal`.
- Las fechas se convierten a `DateTime` o `Date`.
- Los estados se normalizan a un vocabulario cerrado.
- Los pesos actuales se convierten a fracciones.
- Las posiciones se agrupan por activo.
- Las series de retornos se ordenan y deduplican por fecha.
- La evidencia se resume, no se reinterpreta.

---

## 8. Pipeline de procesamiento

### 8.1. Secuencia

```text
request
  → Request.prepare
  → Portfolio.load
  → Policy.load
  → Market.load
  → Strategy.load
  → Snapshot.build
  → KnowledgeBuilder.build
  → Inference.run
  → Eligibility.summarize
  → Compiler.compile
  → Solver.solve
  → SolutionValidator.validate
  → RebalancePlanner.build
  → Decision
  → Response.build
```

### 8.2. Descripción de cada etapa

| Etapa | Entrada | Salida | Propósito |
| --- | --- | --- | --- |
| `Request.prepare` | JSON/mapa | Contexto normalizado | Validar y coordinar adaptadores |
| `Portfolio.load` | Portafolio externo | Valuación y pesos | Calcular estado actual |
| `Policy.load` | Límites externos | `%Policy{}` | Validar la política |
| `Market.load` | Contexto de mercado | Mapa por activo | Normalizar tendencia y frescura |
| `Strategy.load` | Estrategias | `StrategyProfile` | Resumir evidencia histórica |
| `Snapshot.build` | Contexto | Snapshot con hash | Reproducibilidad |
| `KnowledgeBuilder` | Snapshot | Hechos | Conocimiento explícito |
| `Inference.run` | Hechos y reglas | Hechos derivados | Razonamiento |
| `Eligibility.summarize` | Inferencia | Elegibilidad | Estado por estrategia |
| `Compiler.compile` | Elegibles y política | Problema QP | Restricciones |
| `Solver.solve` | Problema | Solución | Optimización |
| `SolutionValidator` | Problema y solución | Validación | Control independiente |
| `RebalancePlanner` | Solución y cartera | Propuesta | Órdenes teóricas |
| `Decision` | Todo lo anterior | Decisión | Explicación |
| `Response.build` | Decisión | Mapa JSON | Salida externa |

### 8.3. Determinismo

El pipeline no usa aleatoriedad. La fecha `as_of` se inyecta explícitamente. El
snapshot incluye versiones de motor, reglas, política y solver. Con los mismos
datos y versiones, la respuesta es reproducible.

---

## 9. Motor de inferencia

### 9.1. Hechos

Un hecho es una afirmación tipada:

```elixir
%Fact{
  subject: {:strategy, "strategy-momentum"},
  predicate: :max_drawdown,
  value: Decimal.new("12.5"),
  unit: "%",
  source: %{kind: :snapshot, ref: snapshot_id},
  observed_at: as_of,
  snapshot_id: snapshot_id
}
```

La identidad semántica se define por `{subject, predicate, object}` o
`{subject, predicate, {:value, value}}`. La procedencia y la evidencia no
alteran la identidad, pero permiten explicar el hecho.

### 9.2. Reglas

Formas de condición soportadas:

```elixir
{:fact, subject, predicate, object}
{:fact_value, subject, predicate, value}
{:not_fact, subject, predicate, object}
{:compare, left, operator, right}
{:in, value, values}
{:all, conditions}
{:any, conditions}
{:not, condition}
```

Conclusiones:

```elixir
{:assert, subject, predicate, object}
{:assert, subject, predicate, object, options}
```

Las reglas tienen `id`, `version`, `description`, `enabled`, `priority`,
`source` y `metadata`. La prioridad ordena la evaluación; no resuelve conflictos
funcionales.

### 9.3. Encadenamiento

`Inference.run/3`:

1. Normaliza y ordena reglas por prioridad.
2. Valida reglas y hechos iniciales.
3. Indexa hechos por predicado.
4. Detecta conflictos iniciales.
5. Itera:
   - evalúa reglas habilitadas;
   - resuelve bindings y soportes;
   - instancia conclusiones;
   - deduplica hechos;
   - registra trazas;
   - repite hasta punto fijo o límite.
6. Devuelve hechos, trazas, conflictos, condiciones desconocidas y estado.

### 9.4. Límites

| Límite | Valor por defecto |
| --- | --- |
| Iteraciones máximas | 50 |
| Hechos máximos | 5 000 |
| Disparos máximos | 10 000 |
| Bindings máximos | 5 000 |
| Traza máxima | 2 000 |

Si se alcanza un límite, el estado es `:limit_reached` y la decisión se
abstiene. No se declara éxito silencioso.

### 9.5. Negación segura

`not_fact` solo se evalúa sobre predicados cerrados declarados. Si el predicado
es abierto, devuelve `:unknown`. La ausencia de información no se convierte en
una conclusión afirmativa.

### 9.6. Conflictos

Los predicados funcionales admiten un único valor por sujeto y predicado:
`eligibility`, `market_trend`, `market_volatility`, `market_regime`,
`regime_fit`, `data_freshness`, `evidence_status` y `compatibility`.

Si dos hechos funcionales contradicen el mismo sujeto, se conservan y se
reportan. La decisión se abstiene si existen conflictos.

### 9.7. Reglas por defecto

El conjunto `DefaultRules` está versionado (`1.0.0`) e incluye reglas de:

- régimen de mercado: `risk_on`, `fragile_bull`, `risk_off`, `weak_bear`,
  `neutral`;
- vinculación estrategia-activo;
- compatibilidad por categoría: `trend_following`, `mean_reversion`,
  `momentum`, `other`;
- tolerancia de volatilidad;
- elegibilidad;
- exclusión por inactividad, evidencia faltante, datos obsoletos o drawdown;
- indeterminación por evidencia parcial;
- advertencias por drawdown, Sharpe negativo, volatilidad, régimen, efectivo e
  invertido.

Las reglas no contienen umbrales de inversión: los umbrales llegan como hechos
de política.

---

## 10. Elegibilidad y hechos

### 10.1. Estados

| Estado | Significado |
| --- | --- |
| `eligible` | Puede participar en la optimización |
| `excluded` | Excluida con motivo explícito |
| `indeterminate` | Evidencia parcial; no se afirma ni se descarta |
| `conflicted` | Hechos contradictorios |
| `undetermined` | No hay hecho de elegibilidad |

### 10.2. Datos por entrada

Cada entrada conserva:

- perfil de estrategia;
- estado;
- encaje de régimen;
- motivos;
- advertencias;
- identificadores de hechos.

### 10.3. Motivos de exclusión

| Código | Significado |
| --- | --- |
| `inactive_status` | Estrategia en `draft`, `paused` o `archived` |
| `missing_evidence` | Sin backtest completado |
| `stale_data` | Datos de mercado obsoletos |
| `drawdown_limit` | Drawdown superior al límite duro |

### 10.4. Motivos de indeterminación

| Código | Significado |
| --- | --- |
| `partial_evidence` | Evidencia incompleta |

La evidencia parcial no se convierte en exclusión.

### 10.5. Advertencias

| Código | Significado |
| --- | --- |
| `high_drawdown` | Drawdown por encima del umbral |
| `negative_sharpe` | Sharpe histórico negativo |
| `high_volatility` | Volatilidad realizada alta |
| `market_volatility_above_tolerance` | Volatilidad superior a la tolerancia |
| `regime_fit_unfavorable` | Régimen desfavorable |
| `trend_regime_unfavorable` | Tendencia desfavorable |
| `mean_reversion_regime_unfavorable` | Régimen desfavorable para reversión |
| `low_cash` | Efectivo por debajo del mínimo |
| `invested_above_limit` | Invertido por encima del máximo |

Las advertencias no alteran la factibilidad, pero reducen la puntuación blanda.

---

## 11. Política y restricciones

### 11.1. Formulación

El compilador construye:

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

Donde:

- `w_i`: peso de la estrategia `i`;
- `cash`: efectivo;
- `μ`: retornos esperados anualizados;
- `Σ`: covarianza anualizada;
- `λ`: aversión al riesgo;
- `soft`: penalización por advertencias;
- `c_turnover = transaction_cost_bps / 10_000`;
- `t_i`: variables de turnover linealizadas;
- `E_{a,i}`: exposición del activo `a` por unidad de capital;
- `cap_a`: límite de exposición del activo `a`.

### 11.2. Restricciones duras

- presupuesto;
- peso máximo por estrategia;
- exposición agregada por activo;
- máximo invertido;
- efectivo mínimo y máximo;
- turnover.

### 11.3. Preferencias blandas

Las advertencias de inferencia se traducen en una penalización lineal. No
alteran la factibilidad; solo influyen en la conveniencia.

### 11.4. Precheck

Antes de resolver, el compilador comprueba:

- que las cotas permiten cubrir el presupuesto;
- que el máximo invertido no es inferior a la suma de cotas;
- que las cotas de activos son compatibles.

Si la política es inviable, devuelve `{:error, {:policy_infeasible, ...}}` y la
decisión es `infeasible`.

### 11.5. Estimación de retornos

- media y covarianza muestral;
- anualización con 252 periodos;
- ventana in-sample del 80 % inicial;
- holdout del 20 % final solo para diagnóstico;
- validación de simetría y semidefinición positiva.

---

## 12. Optimización

### 12.1. Modelo neutral

`Problem` contiene:

- `id`, `sense`;
- variables `:strategy`, `:cash` y `:turnover` con cotas;
- término lineal;
- matriz cuadrática;
- restricciones `:eq`, `:le`, `:ge`;
- metadata: snapshot, política, formulación, supuestos, candidatos, excluidos,
  indeterminados, retornos esperados y covarianza.

`Problem.validate/1` comprueba dimensiones, finitud, simetría, semidefinición
positiva, tipos de restricción y límites.

### 12.2. Solver

`Solver` es un puerto con:

```elixir
@callback capabilities() :: map()
@callback solve(Problem.t(), keyword()) :: {:ok, Solution.t()} | {:error, term()}
```

El solver:

- publica capacidades;
- usa fallback si el backend no está disponible;
- registra `fallback_used`;
- devuelve `:unsupported` si no hay backend;
- no declara MILP ni variables enteras.

### 12.3. `ReferenceQp`

`ReferenceQp` implementa un método de conjunto activo primal para QP convexo
denso:

```text
max  qᵀx − 0.5 xᵀHx
s.t. A_eq x = b_eq
     A_ineq x ≤ b_ineq
     lower ≤ x ≤ upper
```

Distingue:

- `:optimal` si converge y cumple KKT;
- `:feasible` si logra factibilidad sin optimalidad probada;
- `:infeasible` si hay certificado lineal;
- `:feasibility_unknown` si no puede certificar factibilidad;
- `:timeout`, `:error`, `:unsupported`, `:unbounded`.

No es un solver de producción. Es un backend de referencia para desarrollo,
pruebas y demostración.

### 12.4. Estados normalizados

| Estado | Significado |
| --- | --- |
| `optimal` | Solución óptima demostrada |
| `feasible` | Factible, sin optimalidad probada |
| `infeasible` | Infactible |
| `feasibility_unknown` | No se pudo certificar factibilidad |
| `unbounded` | No acotado |
| `timeout` | Tiempo agotado |
| `unsupported` | Problema no soportado |
| `error` | Error del backend |

---

## 13. Validación posterior

`SolutionValidator.validate/3` no confía en el estado del backend:

1. Reconstruye el vector de variables.
2. Comprueba que todos los valores existen y son finitos.
3. Comprueba cotas.
4. Comprueba restricciones lineales.
5. Comprueba el presupuesto.
6. Recalcula el objetivo y lo compara con el reportado.

Si algo no cumple, devuelve `{:error, ...}` y la decisión se abstiene.

---

## 14. Rebalanceo y decisión

### 14.1. Propuesta de rebalanceo

`RebalancePlanner.build/8` compara la solución con la cartera actual:

- pesos objetivo por estrategia;
- pesos actuales si existe mapeo;
- delta en puntos porcentuales;
- pesos por activo y efectivo;
- acción `buy`, `sell` o `hold` según la banda;
- valor y cantidad estimados;
- turnover;
- coste estimado;
- advertencias;
- `execution_allowed: false`.

La propuesta es teórica. No envía órdenes ni modifica pesos objetivo.

### 14.2. Decisión

| Estado | Cuándo |
| --- | --- |
| `proposed` | Hay solución válida y se requiere rebalanceo |
| `maintain` | Hay solución válida y se está dentro de la banda |
| `abstain` | Faltan datos, hay conflictos, el solver falla o la validación rechaza |
| `infeasible` | La política o el solver demuestran infactibilidad |

### 14.3. Motivos de abstención

| Motivo | Significado |
| --- | --- |
| `inference_limit_reached` | La inferencia alcanzó un límite |
| `inference_conflict` | Hechos contradictorios |
| `eligibility_conflict` | Elegibilidad contradictoria |
| `solver_unsupported` | No hay backend disponible |
| `solver_feasibility_unknown` | No se pudo certificar factibilidad |
| `post_validation_failed` | La solución no pasó la validación |
| `no_eligible_candidates` | Ninguna estrategia elegible |
| `returns_unavailable` | Series insuficientes o sin intersección |
| `solver_state` | `timeout`, `error` o `unbounded` |

### 14.4. Explicabilidad

La decisión incluye:

- pesos recomendados;
- efectivo;
- exposiciones por activo;
- órdenes teóricas;
- turnover y coste estimado;
- restricciones activas;
- métricas out-of-sample y por régimen;
- resumen del solver;
- elegibilidad;
- advertencias;
- explicación con formulación, solver, supuestos, política y snapshot.

`Explain.lines/1` traduce la decisión a frases legibles en español.

---

## 15. Especificación de salida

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
| `theoretical_orders` | Órdenes teóricas |
| `turnover_pct` | Turnover estimado |
| `estimated_cost` | Coste estimado |
| `warnings` | Advertencias |
| `eligibility` | Estrategias elegibles, excluidas o indeterminadas |
| `active_constraints` | Restricciones activas |
| `solver` | Backend, estado, iteraciones y optimalidad |
| `out_of_sample` | Diagnóstico fuera de muestra |
| `regime_metrics` | Métricas por régimen |
| `explanation` | Formulación, supuestos, política y validación |
| `inference` | Estado, reglas disparadas, conflictos y desconocidos |
| `readable_explanation` | Lista de frases explicativas |
| `versions` | Versiones de motor, reglas, política y solver |

### 15.1. Opciones de respuesta

```elixir
PortfolioEngine.analyze(request,
  include_facts: true,
  include_trace: true,
  include_problem: true,
  include_snapshot: true
)
```

### 15.2. API pública

| Función | Resultado |
| --- | --- |
| `analyze/2` | Respuesta externa serializable |
| `analyze_json/2` | Respuesta JSON como string |
| `run/2` | Corrida interna completa |
| `explain/2` | Resumen y líneas legibles |

---

## 16. Adaptadores y extensibilidad

### 16.1. Adaptador de portafolio

Convierte posiciones, efectivo y pesos actuales. Calcula valuación y pesos.
Puede sustituirse por una fuente Ecto o un proveedor externo.

### 16.2. Adaptador de política

Normaliza límites y valida la política. Puede recibir un perfil de riesgo.

### 16.3. Adaptador de mercado

Normaliza tendencia, volatilidad, RSI, frescura y precios. Puede sustituirse por
un cálculo técnico o un proveedor de velas.

### 16.4. Adaptador de estrategias

Recibe resultados históricos y construye `StrategyProfile`. No ejecuta el AST
de la estrategia. Puede sustituirse por una consulta al último backtest
completado.

### 16.5. Extensión de reglas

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

### 16.6. Extensión de solver

Implementar el `behaviour`:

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

---

## 17. Seguridad, trazabilidad y reproducibilidad

### 17.1. Seguridad

- No se ejecuta código arbitrario del usuario.
- Las condiciones y conclusiones usan un vocabulario cerrado.
- Los adaptadores validan tipos y rangos.
- La política se valida antes de usarse.
- El solver publica capacidades y estados.
- La validación posterior es independiente.

### 17.2. Trazabilidad

Cada hecho conserva:

- `source`;
- `evidence_ids`;
- `rule_id` y `rule_version`;
- `step`;
- `observed_at`;
- `snapshot_id`.

La inferencia conserva trazas, conflictos y condiciones desconocidas.

### 17.3. Reproducibilidad

`Snapshot` incluye:

- `as_of`;
- cartera, estrategias, mercado y política;
- versiones de motor, reglas, política y solver;
- hash SHA-256 de una representación canónica.

El mismo snapshot produce el mismo `snapshot_id`.

---

## 18. Pruebas y verificación

### 18.1. Comandos

```powershell
cd C:\Users\Reynol\Desktop\trading_strategy_analyzer

mix deps.get
mix compile --warnings-as-errors
mix test test/portfolio_engine
mix precommit
```

### 18.2. Suites

| Suite | Cobertura |
| --- | --- |
| `inference_test.exs` | Hechos, reglas, negación, conflictos, límites |
| `default_rules_test.exs` | Regímenes, elegibilidad, exclusiones, advertencias |
| `constraints_test.exs` | Presupuesto, turnover, cotas, infactibilidad |
| `reference_qp_test.exs` | QP, factibilidad, estados, capacidades |
| `snapshot_test.exs` | Hash reproducible |
| `portfolio_engine_test.exs` | Flujo completo, JSON, equity, abstención, infactible, explicación |

### 18.3. Resultado

La verificación final registra:

- **52 pruebas** en la suite completa;
- **47 pruebas** específicas del motor;
- compilación sin warnings;
- formato correcto;
- demostración funcional con `priv/demo/portfolio_request.json`.

### 18.4. Evidencia declarativa

| Requisito | Evidencia |
| --- | --- |
| Reglas como datos | `Core.Rule`, `DefaultRules` |
| Hechos tipados | `Core.Fact` |
| Motor genérico | `Core.Inference` |
| Negación segura | `:not_fact` con predicados cerrados |
| Política como dato | `Core.Constraints.Policy` |
| Restricciones declarativas | `Core.Constraints.Compiler` |
| Modelo neutral | `Core.Optimization.Problem` |
| Solver intercambiable | `Core.Optimization.Solver` |
| Validación independiente | `Analysis.SolutionValidator` |
| Explicabilidad | `Analysis.Decision`, `Explain` |
| Reproducibilidad | `Analysis.Snapshot` |
| Independencia de infraestructura | Núcleo sin Ecto, Phoenix ni red |

---

## 19. Operación y demostración

### 19.1. Demostración

```powershell
mix run --no-start scripts/demo_portfolio_engine.exs
```

El comando:

1. lee `priv/demo/portfolio_request.json`;
2. ejecuta el motor;
3. imprime la respuesta JSON;
4. imprime la explicación legible;
5. muestra el resumen de la decisión.

### 19.2. Uso desde Elixir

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

### 19.3. Artefactos completos

```elixir
{:ok, response} =
  PortfolioEngine.analyze(json,
    include_facts: true,
    include_trace: true,
    include_problem: true
  )
```

---

## 20. Resultados de la corrida de ejemplo

Con la entrada de demostración, el motor produce una propuesta:

| Resultado | Valor |
| --- | --- |
| Estado | `proposed` |
| Momentum BTC | `70 % → 60.980680 %` |
| Reversión ETH | `30 % → 39.019320 %` |
| Efectivo propuesto | `0.000000 %` |
| Turnover | `9.019320 %` |
| Coste estimado | `9.0193200000` |
| Inferencia | `complete` |
| Reglas disparadas | 8 |
| Hechos | 67 |
| Conflictos | 0 |
| Solver | `reference_qp`, `feasible` |
| Optimalidad | No demostrada |
| Validación | Correcta |

La respuesta incluye restricciones activas, explicación de la formulación,
supuestos, política, snapshot y versión del solver. El estado `feasible` se
declara explícitamente; no se presenta como óptimo probado.

---

## 21. Limitaciones y supuestos

### 21.1. Limitaciones

- QP convexa continua.
- Sin MILP, MIQP, QCP ni variables enteras.
- Sin cortos, margen ni apalancamiento.
- Exposiciones estáticas por estrategia.
- Media y covarianza in-sample.
- Coste de turnover linealizado.
- `ReferenceQp` es un solver de referencia.
- Sin persistencia.
- Sin frontend.
- Sin ejecución de órdenes.

### 21.2. Supuestos

- Los datos de entrada son veraces y provienen de una fuente confiable.
- Las series de retornos están expresadas en fracciones.
- Las fechas son comparables y están en UTC.
- Las exposiciones representan una aproximación estática.
- El holdout es diagnóstico y no se usa para optimizar.
- El mapeo actual de estrategias es explícito; si no existe, no se infiere.

### 21.3. Uso responsable

El proyecto es académico y de demostración. No es un bróker, no emite
asesoramiento financiero, no garantiza rentabilidad y no ejecuta operaciones
reales.

---

## 22. Trabajo futuro

1. **Intérprete del DSL de estrategias:** convertir definiciones declarativas en
   señales y resultados históricos.
2. **Backtesting:** generar las métricas y series que consume este motor.
3. **Análisis técnico:** calcular tendencia, volatilidad y RSI desde velas.
4. **Persistencia:** guardar snapshots, corridas, decisiones y auditoría.
5. **API HTTP o LiveView:** exponer el motor a una interfaz.
6. **Solver de producción:** integrar un backend QP verificado.
7. **Más reglas:** ampliar el catálogo sin modificar el intérprete.
8. **Más activos:** mejorar el modelado de exposición y liquidez.
9. **Costes avanzados:** impacto de mercado y costes por activo.
10. **Validación estadística:** ampliar el análisis fuera de muestra.

Estas fases son extensiones del mismo proyecto. No forman parte de la entrega
actual.

---

## 23. Conclusiones

El proyecto demuestra que un problema financiero complejo puede modelarse con
estructuras declarativas y resolverse con motores genéricos. La separación entre
hechos, reglas, políticas, restricciones y objetivos permite:

- cambiar reglas sin reescribir el motor;
- explicar cada exclusión y cada advertencia;
- validar la solución de forma independiente;
- declarar la incertidumbre en lugar de ocultarla;
- reproducir una corrida con el mismo snapshot;
- conectar nuevas fuentes de datos mediante adaptadores.

La decisión no se limita a devolver pesos. Devuelve un estado, una justificación,
una elegibilidad, restricciones activas, estado del solver y supuestos. Cuando no
hay una asignación admisible, se abstiene.

El componente queda preparado para integrarse con el resto del sistema sin
depender de una interfaz o de una base de datos concretas.

---

## 24. Glosario

| Término | Definición |
| --- | --- |
| **Adaptador** | Módulo que normaliza datos externos al dominio |
| **Abstención** | Resultado que declara ausencia de decisión justificable |
| **Backtest** | Evaluación histórica de una estrategia |
| **Covarianza** | Medida de variación conjunta entre retornos |
| **Drawdown** | Caída desde un máximo previo de capital |
| **Elegibilidad** | Condición que permite participar en la optimización |
| **Hecho** | Afirmación tipada con sujeto, predicado y objeto/valor |
| **Inferencia** | Derivación de hechos a partir de reglas |
| **Política** | Conjunto de límites y preferencias de inversión |
| **QP** | Programación cuadrática |
| **Rebalanceo** | Ajuste de pesos hacia una asignación objetivo |
| **Regla** | Condición y conclusión expresadas como datos |
| **Snapshot** | Representación canónica y hasheable de una corrida |
| **Solver** | Backend que resuelve el problema de optimización |
| **Turnover** | Volumen de cambios de pesos |
| **Valuación** | Cálculo del valor actual de la cartera |

---

## 25. Anexos

### Anexo A. Entrada completa de demostración

```text
priv/demo/portfolio_request.json
```

### Anexo B. Scripts

```text
scripts/generate_demo_request.exs
scripts/demo_portfolio_engine.exs
```

### Anexo C. Documentación complementaria

| Documento | Contenido |
| --- | --- |
| `PORTFOLIO_ENGINE.md` | Guía técnica detallada del motor |
| `GUIA_ENTREGA.md` | Guion corto de demostración y defensa |
| `README.md` | Inicio rápido |

### Anexo D. Inventario de módulos

| Módulo | Responsabilidad |
| --- | --- |
| `PortfolioEngine` | API pública |
| `Adapters.Request` | Entrada única |
| `Adapters.Portfolio` | Cartera y valuación |
| `Adapters.Policy` | Política validada |
| `Adapters.Market` | Contexto de mercado |
| `Adapters.Strategy` | Perfiles de estrategia |
| `Analysis.Pipeline` | Orquestación pura |
| `Analysis.Snapshot` | Reproducibilidad |
| `Analysis.KnowledgeBuilder` | Hechos |
| `Analysis.Eligibility` | Elegibilidad |
| `Analysis.Statistics` | Retornos y covarianza |
| `Analysis.SolutionValidator` | Validación |
| `Analysis.RebalancePlanner` | Propuesta teórica |
| `Analysis.Decision` | Decisión explicable |
| `Core.Fact` | Hecho tipado |
| `Core.Rule` | Regla declarativa |
| `Core.Inference` | Forward chaining |
| `Core.Rules.DefaultRules` | Reglas por defecto |
| `Core.Constraints.Policy` | Política |
| `Core.Constraints.Compiler` | Restricciones |
| `Core.Optimization.Problem` | Modelo neutral |
| `Core.Optimization.Solver` | Puerto de solver |
| `Core.Optimization.Solvers.ReferenceQp` | Solver de referencia |
| `Response` | Salida JSON |
| `Explain` | Explicación legible |

### Anexo E. Checklist de entrega

- [x] Motor implementado.
- [x] Adaptadores de entrada.
- [x] Snapshot reproducible.
- [x] Inferencia declarativa.
- [x] Elegibilidad explicada.
- [x] Política y restricciones.
- [x] Solver QP de referencia.
- [x] Validación independiente.
- [x] Rebalanceo teórico.
- [x] Decisión explicable.
- [x] Respuesta JSON.
- [x] Pruebas automatizadas.
- [x] Demostración funcional.
- [x] Documentación formal.
- [x] Sin frontend.
- [x] Sin base de datos en el núcleo.
- [x] Sin ejecución de órdenes reales.

---

**Fin del documento.**
