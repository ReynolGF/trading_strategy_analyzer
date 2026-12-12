defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.Constraints.Policy do
  @moduledoc """
  Política de inversión para una corrida de análisis.

  Los límites se expresan en porcentaje (0–100) para mantener el mismo
  lenguaje que la interfaz existente. El compilador los convierte a fracciones
  antes de construir el problema de optimización.

  La política no se relaja automáticamente. Cualquier cambio debe venir en
  `attrs` y queda registrado en el snapshot de la corrida.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Support.JSON
  alias TradingStrategyAnalyzer.PortfolioEngine.Support.Money

  @version "1.0.0"

  @enforce_keys [:portfolio_id]
  defstruct portfolio_id: nil,
            base_currency: "USD",
            risk_aversion: Decimal.new("2.0"),
            max_strategy_weight_pct: Decimal.new("50"),
            max_asset_exposure_pct: Decimal.new("50"),
            max_invested_pct: Decimal.new("100"),
            min_cash_pct: Decimal.new("0"),
            max_cash_pct: Decimal.new("100"),
            max_strategy_drawdown_pct: Decimal.new("60"),
            warning_strategy_drawdown_pct: Decimal.new("30"),
            warning_volatility_pct: Decimal.new("4.0"),
            max_data_age_days: 10,
            min_observations: 20,
            transaction_cost_bps: Decimal.new("0"),
            rebalance_band_pct: Decimal.new("1.0"),
            min_improvement_pct: Decimal.new("0"),
            warning_penalty_pct: Decimal.new("0.25"),
            asset_caps: %{},
            version: @version

  @type t :: %__MODULE__{}

  @numeric_fields [
    :risk_aversion,
    :max_strategy_weight_pct,
    :max_asset_exposure_pct,
    :max_invested_pct,
    :min_cash_pct,
    :max_cash_pct,
    :max_strategy_drawdown_pct,
    :warning_strategy_drawdown_pct,
    :warning_volatility_pct,
    :transaction_cost_bps,
    :rebalance_band_pct,
    :min_improvement_pct,
    :warning_penalty_pct
  ]

  @doc """
  Construye una política a partir del portafolio, el perfil de riesgo
  existente y los parámetros explícitos de la corrida.
  """
  def from_portfolio(portfolio, risk_profile \\ nil, attrs \\ %{}) do
    attrs = normalize_attrs(attrs)
    defaults = defaults(portfolio, risk_profile)

    policy =
      Enum.reduce(attrs, defaults, fn {key, value}, policy ->
        case key do
          :asset_caps ->
            %{policy | asset_caps: normalize_asset_caps(value)}

          :max_data_age_days ->
            %{policy | max_data_age_days: normalize_integer(value, policy.max_data_age_days)}

          :min_observations ->
            %{policy | min_observations: normalize_integer(value, policy.min_observations)}

          key when key in @numeric_fields ->
            Map.put(policy, key, Money.new(value))

          _ ->
            policy
        end
      end)

    validate(policy)
  end

  def defaults(portfolio, risk_profile \\ nil) do
    max_invested =
      case risk_profile do
        %{max_exposure_pct: %Decimal{} = value} -> value
        _ -> Decimal.new("100")
      end

    %__MODULE__{
      portfolio_id: portfolio.id,
      base_currency: Map.get(portfolio, :base_currency) || "USD",
      max_invested_pct: max_invested,
      version: @version
    }
  end

  @doc "Valida coherencia y rangos de la política."
  def validate(%__MODULE__{} = policy) do
    errors =
      []
      |> require_positive(policy.risk_aversion, :risk_aversion)
      |> require_range(policy.max_strategy_weight_pct, 0, 100, :max_strategy_weight_pct)
      |> require_range(policy.max_asset_exposure_pct, 0, 100, :max_asset_exposure_pct)
      |> require_range(policy.max_invested_pct, 0, 100, :max_invested_pct)
      |> require_range(policy.min_cash_pct, 0, 100, :min_cash_pct)
      |> require_range(policy.max_cash_pct, 0, 100, :max_cash_pct)
      |> require_range(policy.max_strategy_drawdown_pct, 0, 100, :max_strategy_drawdown_pct)
      |> require_range(
        policy.warning_strategy_drawdown_pct,
        0,
        100,
        :warning_strategy_drawdown_pct
      )
      |> require_positive(policy.warning_volatility_pct, :warning_volatility_pct)
      |> require_positive_integer(policy.max_data_age_days, :max_data_age_days)
      |> require_min_integer(policy.min_observations, 2, :min_observations)
      |> require_non_negative(policy.transaction_cost_bps, :transaction_cost_bps)
      |> require_non_negative(policy.rebalance_band_pct, :rebalance_band_pct)
      |> require_non_negative(policy.min_improvement_pct, :min_improvement_pct)
      |> require_non_negative(policy.warning_penalty_pct, :warning_penalty_pct)
      |> validate_cash_range(policy)
      |> validate_warning_drawdown(policy)
      |> validate_asset_caps(policy)

    case errors do
      [] -> {:ok, policy}
      errors -> {:error, {:invalid_policy, errors}}
    end
  end

  def validate(_), do: {:error, {:invalid_policy, [:not_a_policy]}}

  @doc "Límite de exposición agregada para un activo, en porcentaje."
  def asset_cap(%__MODULE__{} = policy, asset_id) do
    Map.get(policy.asset_caps, asset_id, policy.max_asset_exposure_pct)
  end

  def version, do: @version

  def to_map(%__MODULE__{} = policy) do
    policy
    |> Map.from_struct()
    |> JSON.sanitize()
  end

  defp normalize_attrs(attrs) when is_map(attrs) do
    Map.new(attrs, fn {key, value} ->
      key =
        if is_binary(key) do
          try do
            String.to_existing_atom(key)
          rescue
            ArgumentError -> key
          end
        else
          key
        end

      {key, value}
    end)
  end

  defp normalize_attrs(_), do: %{}

  defp normalize_asset_caps(caps) when is_map(caps) do
    Enum.reduce(caps, %{}, fn {asset_id, value}, acc ->
      case normalize_empty(value) do
        nil ->
          acc

        value ->
          case Money.parse(value) do
            {:ok, cap} -> Map.put(acc, to_string(asset_id), cap)
            _ -> acc
          end
      end
    end)
  end

  defp normalize_asset_caps(_), do: %{}

  defp normalize_empty(""), do: nil
  defp normalize_empty(nil), do: nil
  defp normalize_empty(value), do: value

  defp normalize_integer(nil, default), do: default
  defp normalize_integer(value, _default) when is_integer(value), do: value

  defp normalize_integer(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _ -> default
    end
  end

  defp normalize_integer(_value, default), do: default

  defp require_positive(errors, value, field) do
    if Money.positive?(value), do: errors, else: [{field, :must_be_positive} | errors]
  end

  defp require_non_negative(errors, value, field) do
    if Money.gte?(value, 0), do: errors, else: [{field, :must_be_non_negative} | errors]
  end

  defp require_range(errors, value, min, max, field) do
    if Money.gte?(value, min) and Money.lte?(value, max) do
      errors
    else
      [{field, {:must_be_between, min, max}} | errors]
    end
  end

  defp require_positive_integer(errors, value, _field) when is_integer(value) and value > 0,
    do: errors

  defp require_positive_integer(errors, _value, field),
    do: [{field, :must_be_positive_integer} | errors]

  defp require_min_integer(errors, value, min, _field)
       when is_integer(value) and value >= min,
       do: errors

  defp require_min_integer(errors, _value, min, field),
    do: [{field, {:must_be_at_least, min}} | errors]

  defp validate_cash_range(errors, policy) do
    if Money.lte?(policy.min_cash_pct, policy.max_cash_pct) do
      errors
    else
      [{:cash_range, :min_greater_than_max} | errors]
    end
  end

  defp validate_warning_drawdown(errors, policy) do
    if Money.lte?(policy.warning_strategy_drawdown_pct, policy.max_strategy_drawdown_pct) do
      errors
    else
      [{:warning_strategy_drawdown_pct, :must_not_exceed_hard_limit} | errors]
    end
  end

  defp validate_asset_caps(errors, policy) do
    Enum.reduce(policy.asset_caps, errors, fn {asset_id, cap}, errors ->
      if Money.gte?(cap, 0) and Money.lte?(cap, 100) do
        errors
      else
        [{:asset_caps, asset_id, :must_be_between_0_and_100} | errors]
      end
    end)
  end
end
