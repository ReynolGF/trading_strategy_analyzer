defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.Rules.DefaultRules do
  @moduledoc """
  Conjunto inicial, pequeño y versionado de reglas financieras.

  Estas reglas no contienen umbrales de inversión: los umbrales llegan como
  hechos de política. La versión se persiste junto con cada corrida para que
  una conclusión pueda reproducirse.

  La compatibilidad por régimen se apoya en hechos explícitos
  `supported_regime` y `market_trend`; si falta alguno, la estrategia queda
  indeterminada en lugar de ser descartada en silencio.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Rule

  @version "1.0.0"

  def version, do: @version

  def rules do
    [
      market_regime_risk_on(),
      market_regime_fragile_bull(),
      market_regime_risk_off(),
      market_regime_weak_bear(),
      market_regime_neutral(),
      strategy_market_regime(),
      regime_fit_trend_following_supported(),
      regime_fit_trend_following_unfavorable(),
      regime_fit_mean_reversion_supported(),
      regime_fit_mean_reversion_unfavorable(),
      regime_fit_momentum_supported(),
      regime_fit_momentum_unfavorable(),
      warning_volatility_tolerance(),
      warning_regime_fit_unfavorable(),
      eligible_supported_regime(),
      excluded_inactive(),
      excluded_missing_evidence(),
      indeterminate_partial_evidence(),
      excluded_stale_data(),
      excluded_drawdown(),
      warning_high_drawdown(),
      warning_negative_sharpe(),
      warning_high_volatility(),
      warning_trend_regime(),
      warning_mean_reversion_regime(),
      warning_low_cash(),
      warning_invested_above_limit()
    ]
  end

  defp market_regime_risk_on do
    %Rule{
      id: :market_regime_risk_on,
      version: @version,
      description: "Tendencia alcista con volatilidad baja/normal: régimen risk-on.",
      conditions:
        {:all,
         [
           {:fact, {:market, {:var, :asset}}, :trend, :bullish},
           {:fact, {:market, {:var, :asset}}, :volatility_regime, {:var, :volatility}},
           {:in, {:var, :volatility}, [:low, :normal]}
         ]},
      conclusions: [
        {:assert, {:market, {:var, :asset}}, :market_regime, :risk_on}
      ]
    }
  end

  defp market_regime_fragile_bull do
    %Rule{
      id: :market_regime_fragile_bull,
      version: @version,
      description: "Tendencia alcista con volatilidad alta/extrema: bull frágil.",
      conditions:
        {:all,
         [
           {:fact, {:market, {:var, :asset}}, :trend, :bullish},
           {:fact, {:market, {:var, :asset}}, :volatility_regime, {:var, :volatility}},
           {:in, {:var, :volatility}, [:high, :extreme]}
         ]},
      conclusions: [
        {:assert, {:market, {:var, :asset}}, :market_regime, :fragile_bull}
      ]
    }
  end

  defp market_regime_risk_off do
    %Rule{
      id: :market_regime_risk_off,
      version: @version,
      description: "Tendencia bajista con volatilidad alta/extrema: risk-off.",
      conditions:
        {:all,
         [
           {:fact, {:market, {:var, :asset}}, :trend, :bearish},
           {:fact, {:market, {:var, :asset}}, :volatility_regime, {:var, :volatility}},
           {:in, {:var, :volatility}, [:high, :extreme]}
         ]},
      conclusions: [
        {:assert, {:market, {:var, :asset}}, :market_regime, :risk_off}
      ]
    }
  end

  defp market_regime_weak_bear do
    %Rule{
      id: :market_regime_weak_bear,
      version: @version,
      description: "Tendencia bajista con volatilidad baja/normal: bear débil.",
      conditions:
        {:all,
         [
           {:fact, {:market, {:var, :asset}}, :trend, :bearish},
           {:fact, {:market, {:var, :asset}}, :volatility_regime, {:var, :volatility}},
           {:in, {:var, :volatility}, [:low, :normal]}
         ]},
      conclusions: [
        {:assert, {:market, {:var, :asset}}, :market_regime, :weak_bear}
      ]
    }
  end

  defp market_regime_neutral do
    %Rule{
      id: :market_regime_neutral,
      version: @version,
      description: "Mercado lateral; el régimen de volatilidad se conserva aparte.",
      conditions:
        {:all,
         [
           {:fact, {:market, {:var, :asset}}, :trend, :sideways},
           {:fact, {:market, {:var, :asset}}, :volatility_regime, {:var, :volatility}},
           {:in, {:var, :volatility}, [:low, :normal, :high, :extreme]}
         ]},
      conclusions: [
        {:assert, {:market, {:var, :asset}}, :market_regime, :neutral}
      ]
    }
  end

  defp strategy_market_regime do
    %Rule{
      id: :strategy_market_regime,
      version: @version,
      description: "Vincula el régimen del activo primario con la estrategia.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :primary_asset, {:var, :asset}},
           {:fact, {:market, {:var, :asset}}, :market_regime, {:var, :regime}}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :market_regime, {:var, :regime}}
      ]
    }
  end

  defp regime_fit_trend_following_supported do
    %Rule{
      id: :regime_fit_trend_following_supported,
      version: @version,
      description: "Tendencia seguida en un régimen con dirección alcista o bear débil.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :category, :trend_following},
           {:fact, {:strategy, {:var, :strategy_id}}, :market_regime, {:var, :regime}},
           {:in, {:var, :regime}, [:risk_on, :fragile_bull, :weak_bear]}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :regime_fit, :supported}
      ]
    }
  end

  defp regime_fit_trend_following_unfavorable do
    %Rule{
      id: :regime_fit_trend_following_unfavorable,
      version: @version,
      description: "Tendencia seguida en risk-off o mercado lateral.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :category, :trend_following},
           {:fact, {:strategy, {:var, :strategy_id}}, :market_regime, {:var, :regime}},
           {:in, {:var, :regime}, [:risk_off, :neutral]}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :regime_fit, :unfavorable}
      ]
    }
  end

  defp regime_fit_mean_reversion_supported do
    %Rule{
      id: :regime_fit_mean_reversion_supported,
      version: @version,
      description: "Reversión en lateral, bear débil o risk-off.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :category, :mean_reversion},
           {:fact, {:strategy, {:var, :strategy_id}}, :market_regime, {:var, :regime}},
           {:in, {:var, :regime}, [:neutral, :weak_bear, :risk_off]}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :regime_fit, :supported}
      ]
    }
  end

  defp regime_fit_mean_reversion_unfavorable do
    %Rule{
      id: :regime_fit_mean_reversion_unfavorable,
      version: @version,
      description: "Reversión en tendencia alcista fuerte o frágil.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :category, :mean_reversion},
           {:fact, {:strategy, {:var, :strategy_id}}, :market_regime, {:var, :regime}},
           {:in, {:var, :regime}, [:risk_on, :fragile_bull]}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :regime_fit, :unfavorable}
      ]
    }
  end

  defp regime_fit_momentum_supported do
    %Rule{
      id: :regime_fit_momentum_supported,
      version: @version,
      description: "Momentum en tendencia alcista, incluyendo bull frágil.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :category, :momentum},
           {:fact, {:strategy, {:var, :strategy_id}}, :market_regime, {:var, :regime}},
           {:in, {:var, :regime}, [:risk_on, :fragile_bull]}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :regime_fit, :supported}
      ]
    }
  end

  defp regime_fit_momentum_unfavorable do
    %Rule{
      id: :regime_fit_momentum_unfavorable,
      version: @version,
      description: "Momentum en regímenes sin impulso alcista claro.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :category, :momentum},
           {:fact, {:strategy, {:var, :strategy_id}}, :market_regime, {:var, :regime}},
           {:in, {:var, :regime}, [:risk_off, :weak_bear, :neutral]}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :regime_fit, :unfavorable}
      ]
    }
  end

  defp warning_volatility_tolerance do
    %Rule{
      id: :warning_volatility_tolerance,
      version: @version,
      description: "La volatilidad realizada del activo supera la tolerancia declarada.",
      conditions:
        {:all,
         [
           {:fact_value, {:strategy, {:var, :strategy_id}}, :market_volatility_pct,
            {:var, :market_vol}},
           {:fact_value, {:strategy, {:var, :strategy_id}}, :volatility_tolerance_pct,
            {:var, :tolerance}},
           {:compare, {:var, :market_vol}, :gt, {:var, :tolerance}}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :warning, :market_volatility_above_tolerance}
      ]
    }
  end

  defp warning_regime_fit_unfavorable do
    %Rule{
      id: :warning_regime_fit_unfavorable,
      version: @version,
      description: "La estrategia no encaja con el régimen de mercado observado.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :regime_fit, :unfavorable}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :warning, :regime_fit_unfavorable}
      ]
    }
  end

  defp eligible_supported_regime do
    %Rule{
      id: :eligible_supported_regime,
      version: @version,
      description:
        "Una estrategia activa, con evidencia completa y régimen compatible, es elegible.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :status, :active},
           {:fact, {:strategy, {:var, :strategy_id}}, :evidence_status, :complete},
           {:fact, {:strategy, {:var, :strategy_id}}, :data_freshness, :fresh},
           {:fact, {:strategy, {:var, :strategy_id}}, :supported_regime, {:var, :regime}},
           {:fact, {:strategy, {:var, :strategy_id}}, :market_trend, {:var, :regime}},
           {:fact_value, {:strategy, {:var, :strategy_id}}, :max_drawdown, {:var, :drawdown}},
           {:fact_value, {:policy, :portfolio}, :max_strategy_drawdown, {:var, :max_drawdown}},
           {:compare, {:var, :drawdown}, :lte, {:var, :max_drawdown}}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :eligibility, :eligible},
        {:assert, {:strategy, {:var, :strategy_id}}, :compatibility, :supported}
      ]
    }
  end

  defp excluded_inactive do
    %Rule{
      id: :excluded_inactive,
      version: @version,
      description: "Una estrategia no activa se excluye con motivo explícito.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :status, {:var, :status}},
           {:in, {:var, :status}, [:draft, :paused, :archived]}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :eligibility, :excluded},
        {:assert, {:strategy, {:var, :strategy_id}}, :exclusion_reason, :inactive_status}
      ]
    }
  end

  defp excluded_missing_evidence do
    %Rule{
      id: :excluded_missing_evidence,
      version: @version,
      description: "Sin evidencia histórica no se afirma elegibilidad.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :evidence_status, :missing}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :eligibility, :excluded},
        {:assert, {:strategy, {:var, :strategy_id}}, :exclusion_reason, :missing_evidence}
      ]
    }
  end

  defp indeterminate_partial_evidence do
    %Rule{
      id: :indeterminate_partial_evidence,
      version: @version,
      description: "Evidencia incompleta produce un resultado indeterminado, no una exclusión.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :evidence_status, :partial}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :eligibility, :indeterminate},
        {:assert, {:strategy, {:var, :strategy_id}}, :indeterminate_reason, :partial_evidence}
      ]
    }
  end

  defp excluded_stale_data do
    %Rule{
      id: :excluded_stale_data,
      version: @version,
      description: "Datos de mercado obsoletos excluyen la estrategia de la optimización.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :data_freshness, :stale}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :eligibility, :excluded},
        {:assert, {:strategy, {:var, :strategy_id}}, :exclusion_reason, :stale_data}
      ]
    }
  end

  defp excluded_drawdown do
    %Rule{
      id: :excluded_drawdown,
      version: @version,
      description: "Un drawdown histórico superior al límite duro excluye la estrategia.",
      conditions:
        {:all,
         [
           {:fact_value, {:strategy, {:var, :strategy_id}}, :max_drawdown, {:var, :drawdown}},
           {:fact_value, {:policy, :portfolio}, :max_strategy_drawdown, {:var, :max_drawdown}},
           {:compare, {:var, :drawdown}, :gt, {:var, :max_drawdown}}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :eligibility, :excluded},
        {:assert, {:strategy, {:var, :strategy_id}}, :exclusion_reason, :drawdown_limit}
      ]
    }
  end

  defp warning_high_drawdown do
    %Rule{
      id: :warning_high_drawdown,
      version: @version,
      description: "Drawdown por encima del umbral de advertencia, aunque sea admisible.",
      conditions:
        {:all,
         [
           {:fact_value, {:strategy, {:var, :strategy_id}}, :max_drawdown, {:var, :drawdown}},
           {:fact_value, {:policy, :portfolio}, :warning_strategy_drawdown, {:var, :threshold}},
           {:compare, {:var, :drawdown}, :gt, {:var, :threshold}}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :warning, :high_drawdown}
      ]
    }
  end

  defp warning_negative_sharpe do
    %Rule{
      id: :warning_negative_sharpe,
      version: @version,
      description: "Sharpe histórico negativo es una advertencia, no una garantía futura.",
      conditions:
        {:all,
         [
           {:fact_value, {:strategy, {:var, :strategy_id}}, :sharpe, {:var, :sharpe}},
           {:compare, {:var, :sharpe}, :lt, 0}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :warning, :negative_sharpe}
      ]
    }
  end

  defp warning_high_volatility do
    %Rule{
      id: :warning_high_volatility,
      version: @version,
      description: "Volatilidad realizada superior al umbral de advertencia.",
      conditions:
        {:all,
         [
           {:fact_value, {:strategy, {:var, :strategy_id}}, :volatility, {:var, :volatility}},
           {:fact_value, {:policy, :portfolio}, :warning_volatility, {:var, :threshold}},
           {:compare, {:var, :volatility}, :gt, {:var, :threshold}}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :warning, :high_volatility}
      ]
    }
  end

  defp warning_trend_regime do
    %Rule{
      id: :warning_trend_regime,
      version: @version,
      description: "Una estrategia de tendencia en mercado bajista requiere revisión.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :category, :trend_following},
           {:fact, {:strategy, {:var, :strategy_id}}, :market_trend, :bearish}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :warning, :trend_regime_unfavorable}
      ]
    }
  end

  defp warning_mean_reversion_regime do
    %Rule{
      id: :warning_mean_reversion_regime,
      version: @version,
      description: "Una estrategia de reversión en mercado alcista requiere revisión.",
      conditions:
        {:all,
         [
           {:fact, {:strategy, {:var, :strategy_id}}, :category, :mean_reversion},
           {:fact, {:strategy, {:var, :strategy_id}}, :market_trend, :bullish}
         ]},
      conclusions: [
        {:assert, {:strategy, {:var, :strategy_id}}, :warning, :mean_reversion_regime_unfavorable}
      ]
    }
  end

  defp warning_low_cash do
    %Rule{
      id: :warning_low_cash,
      version: @version,
      description: "Efectivo por debajo del mínimo de política.",
      conditions:
        {:all,
         [
           {:fact_value, {:portfolio, :current}, :cash_weight, {:var, :cash}},
           {:fact_value, {:policy, :portfolio}, :min_cash_weight, {:var, :minimum}},
           {:compare, {:var, :cash}, :lt, {:var, :minimum}}
         ]},
      conclusions: [
        {:assert, {:portfolio, :current}, :warning, :low_cash}
      ]
    }
  end

  defp warning_invested_above_limit do
    %Rule{
      id: :warning_invested_above_limit,
      version: @version,
      description: "Exposición invertida actual por encima del máximo de política.",
      conditions:
        {:all,
         [
           {:fact_value, {:portfolio, :current}, :invested_weight, {:var, :invested}},
           {:fact_value, {:policy, :portfolio}, :max_invested_weight, {:var, :maximum}},
           {:compare, {:var, :invested}, :gt, {:var, :maximum}}
         ]},
      conclusions: [
        {:assert, {:portfolio, :current}, :warning, :invested_above_limit}
      ]
    }
  end
end
