defmodule TradingStrategyAnalyzer.PortfolioEngine.Adapters.Policy do
  @moduledoc """
  Adaptador de entrada de la política de inversión.

  La política externa es un mapa de límites en porcentaje. Se normaliza a
  `Core.Constraints.Policy`, que valida rangos y coherencia antes de compilar
  las restricciones. El motor nunca relaja límites automáticamente.

  Opcionalmente recibe un perfil de riesgo con `max_exposure_pct`; si existe,
  se usa como valor por defecto de `max_invested_pct` cuando la política no lo
  especifica.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Constraints.Policy
  alias TradingStrategyAnalyzer.PortfolioEngine.Adapters.Helpers

  def load(portfolio, raw_policy, raw_risk_profile \\ nil) do
    risk_profile = normalize_risk_profile(raw_risk_profile)
    attrs = normalize_policy(raw_policy)

    case Policy.from_portfolio(portfolio, risk_profile, attrs) do
      {:ok, policy} -> {:ok, policy}
      {:error, reason} -> {:error, {:invalid_policy, reason}}
    end
  end

  defp normalize_policy(nil), do: %{}
  defp normalize_policy(policy) when is_map(policy), do: policy
  defp normalize_policy(_), do: %{}

  defp normalize_risk_profile(nil), do: nil

  defp normalize_risk_profile(profile) when is_map(profile) do
    case Helpers.get(profile, :max_exposure_pct) do
      nil ->
        nil

      value ->
        case Helpers.decimal(value, :risk_profile_max_exposure_pct) do
          {:ok, decimal} -> %{max_exposure_pct: decimal}
          _ -> nil
        end
    end
  end

  defp normalize_risk_profile(_), do: nil
end
