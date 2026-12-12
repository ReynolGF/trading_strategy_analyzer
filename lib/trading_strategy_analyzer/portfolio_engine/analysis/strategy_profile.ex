defmodule TradingStrategyAnalyzer.PortfolioEngine.Analysis.StrategyProfile do
  @moduledoc """
  Perfil de estrategia usado por inferencia y optimización.

  Separa evidencia histórica (backtests), supuestos de categoría/régimen y
  exposición estimada a activos. Los campos numéricos monetarios y de riesgo
  se conservan como `Decimal`; las series de retornos son fracciones.
  """

  defstruct id: nil,
            name: nil,
            version: nil,
            status: nil,
            category: :other,
            supported_regimes: [],
            volatility_tolerance_pct: Decimal.new("4.0"),
            max_drawdown_pct: nil,
            annualized_return_pct: nil,
            sharpe: nil,
            volatility_pct: nil,
            exposures: %{},
            return_series: [],
            in_sample_return_series: [],
            out_of_sample_return_series: [],
            out_of_sample_metrics: %{},
            regime_metrics: %{},
            evidence_status: :missing,
            data_freshness: :stale,
            primary_asset_id: nil,
            primary_asset_symbol: nil,
            market_trend: :unknown,
            market_volatility: :unknown,
            warnings: [],
            provenance: %{},
            assumptions: []

  @type t :: %__MODULE__{}

  def evidence_complete?(%__MODULE__{evidence_status: :complete}), do: true
  def evidence_complete?(%__MODULE__{}), do: false

  def warning_codes(%__MODULE__{warnings: warnings}) do
    warnings
    |> Enum.map(fn
      %{code: code} -> code
      code -> code
    end)
    |> Enum.uniq()
  end

  def to_map(%__MODULE__{} = profile) do
    %{
      id: profile.id,
      name: profile.name,
      version: profile.version,
      status: profile.status,
      category: profile.category,
      supported_regimes: profile.supported_regimes,
      volatility_tolerance_pct: profile.volatility_tolerance_pct,
      max_drawdown_pct: profile.max_drawdown_pct,
      annualized_return_pct: profile.annualized_return_pct,
      sharpe: profile.sharpe,
      volatility_pct: profile.volatility_pct,
      exposures: profile.exposures,
      out_of_sample_metrics: profile.out_of_sample_metrics,
      regime_metrics: profile.regime_metrics,
      evidence_status: profile.evidence_status,
      data_freshness: profile.data_freshness,
      primary_asset_id: profile.primary_asset_id,
      primary_asset_symbol: profile.primary_asset_symbol,
      market_trend: profile.market_trend,
      market_volatility: profile.market_volatility,
      warnings: profile.warnings,
      provenance: profile.provenance,
      assumptions: profile.assumptions
    }
  end
end
