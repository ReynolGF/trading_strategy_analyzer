defmodule TradingStrategyAnalyzer.PortfolioEngine.Analysis.RebalancePlanner do
  @moduledoc """
  Compara la solución con la cartera actual y construye una propuesta teórica.

  No envía órdenes ni modifica pesos objetivo. Los deltas se expresan en puntos
  porcentuales y las cantidades son estimaciones con el último precio conocido.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Support.Money

  def build(
        solution,
        problem,
        validation,
        valuation,
        prices,
        policy,
        profiles,
        current_strategy_weights \\ nil
      ) do
    candidates = Enum.filter(problem.variables, &(&1.kind == :strategy))
    weight_by_id = validation.values
    mapped? = is_map(current_strategy_weights)
    name_by_id = Map.new(profiles, &{&1.id, &1.name})

    strategy_ids =
      (Enum.map(candidates, & &1.id) ++ Map.keys(current_strategy_weights || %{}))
      |> Enum.uniq()
      |> Enum.sort()

    strategy_weights =
      Enum.map(strategy_ids, fn strategy_id ->
        target_fraction = Map.get(weight_by_id, strategy_id, 0.0)
        target_pct = decimal_pct(target_fraction)

        if mapped? do
          current_fraction =
            Map.get(current_strategy_weights, strategy_id, 0.0) |> decimal_to_float()

          current_pct = decimal_pct(current_fraction)

          %{
            strategy_id: strategy_id,
            name: Map.get(name_by_id, strategy_id, to_string(strategy_id)),
            target_pct: target_pct,
            current_pct: current_pct,
            delta_pct: Money.sub(target_pct, current_pct),
            mapping_status: :mapped
          }
        else
          %{
            strategy_id: strategy_id,
            name: Map.get(name_by_id, strategy_id, to_string(strategy_id)),
            target_pct: target_pct,
            current_pct: nil,
            delta_pct: nil,
            mapping_status: :no_current_strategy_mapping
          }
        end
      end)

    strategy_turnover_fraction =
      if mapped? do
        Enum.reduce(strategy_weights, 0.0, fn row, acc ->
          acc +
            abs(decimal_to_float(row.target_pct) - decimal_to_float(row.current_pct)) / 100.0
        end)
      else
        0.0
      end

    cash_fraction = Map.get(weight_by_id, :cash, solution.cash || 0.0)
    current_assets = Map.new(valuation.rows, fn row -> {row.asset_id, row.weight} end)
    current_cash_pct = Money.pct(valuation.cash, valuation.total_value)

    asset_ids =
      profiles
      |> Enum.flat_map(fn profile -> Map.keys(profile.exposures || %{}) end)
      |> Enum.concat(Map.keys(current_assets))
      |> Enum.uniq()
      |> Enum.sort()

    exposure_by_id = Map.new(profiles, fn profile -> {profile.id, profile.exposures || %{}} end)

    assets =
      Enum.map(asset_ids, fn asset_id ->
        proposed_fraction =
          candidates
          |> Enum.reduce(0.0, fn variable, acc ->
            exposure =
              exposure_by_id
              |> Map.get(variable.id, %{})
              |> Map.get(asset_id, Decimal.new("0"))
              |> Money.to_float()

            acc + exposure * Map.get(weight_by_id, variable.id, 0.0)
          end)

        proposed_pct = decimal_pct(proposed_fraction)
        current_pct = Map.get(current_assets, asset_id, Decimal.new("0")) |> Money.new()
        delta_pct = Money.sub(proposed_pct, current_pct)
        info = Map.get(prices, asset_id, %{})
        price = info[:price] || info["price"]
        symbol = info[:symbol] || info["symbol"] || to_string(asset_id)
        name = info[:name] || info["name"] || symbol

        %{
          asset_id: asset_id,
          symbol: symbol,
          name: name,
          current_pct: current_pct,
          proposed_pct: proposed_pct,
          delta_pct: delta_pct,
          action: action(delta_pct, policy.rebalance_band_pct),
          price: price,
          estimated_value: estimated_value(delta_pct, valuation.total_value),
          estimated_quantity: estimated_quantity(delta_pct, valuation.total_value, price)
        }
      end)

    cash_row = %{
      asset_id: :cash,
      symbol: "CASH",
      name: "Efectivo",
      current_pct: current_cash_pct,
      proposed_pct: decimal_pct(cash_fraction),
      delta_pct: Money.sub(decimal_pct(cash_fraction), current_cash_pct),
      action:
        action(Money.sub(decimal_pct(cash_fraction), current_cash_pct), policy.rebalance_band_pct),
      price: Decimal.new("1"),
      estimated_value: Decimal.new("0"),
      estimated_quantity: Decimal.new("0")
    }

    all_assets = assets ++ [cash_row]
    asset_turnover_pct = turnover_pct(all_assets)
    strategy_turnover_pct = decimal_pct(strategy_turnover_fraction / 2)
    strategy_turnover_l1_pct = decimal_pct(strategy_turnover_fraction)
    turnover_pct = if mapped?, do: strategy_turnover_pct, else: asset_turnover_pct

    cost_turnover_fraction =
      if mapped?, do: strategy_turnover_fraction, else: Money.div(turnover_pct, 100)

    cost_bps = policy.transaction_cost_bps

    estimated_cost =
      Money.mult(
        Money.mult(cost_turnover_fraction, valuation.total_value),
        Money.div(cost_bps, 10000)
      )

    strategy_rebalance? =
      mapped? and
        Enum.any?(strategy_weights, fn row ->
          Money.abs(row.delta_pct) |> Money.gt?(policy.rebalance_band_pct)
        end)

    asset_rebalance? =
      Enum.any?(all_assets, &(Money.abs(&1.delta_pct) |> Money.gt?(policy.rebalance_band_pct)))

    requires_rebalance? = strategy_rebalance? or asset_rebalance?

    theoretical_orders =
      all_assets
      |> Enum.filter(&(&1.action in ["buy", "sell"]))
      |> Enum.map(fn row ->
        %{
          asset_id: row.asset_id,
          symbol: row.symbol,
          side: if(row.action == "buy", do: "buy", else: "sell"),
          delta_pct: row.delta_pct,
          estimated_value: row.estimated_value,
          estimated_quantity: row.estimated_quantity,
          price: row.price,
          theoretical: true
        }
      end)

    warnings =
      []
      |> maybe_warning(
        Enum.any?(assets, &(is_nil(&1.price) or Money.zero?(&1.price))),
        :missing_price_for_some_assets
      )
      |> maybe_warning(
        cost_bps == nil or Money.zero?(cost_bps),
        :transaction_costs_not_configured
      )
      |> maybe_warning(not mapped?, :no_current_strategy_weights)

    %{
      status: if(requires_rebalance?, do: :rebalance, else: :maintain),
      strategy_weights: strategy_weights,
      current_strategy_weights: if(mapped?, do: current_strategy_weights, else: nil),
      cash_pct: decimal_pct(cash_fraction),
      current_cash_pct: current_cash_pct,
      assets: all_assets,
      asset_exposures: Map.new(assets, &{&1.asset_id, &1}),
      theoretical_orders: theoretical_orders,
      turnover_pct: turnover_pct,
      strategy_turnover_pct: strategy_turnover_pct,
      strategy_turnover_l1_pct: strategy_turnover_l1_pct,
      asset_turnover_pct: asset_turnover_pct,
      estimated_cost: estimated_cost,
      cost_basis:
        cond do
          Money.zero?(cost_bps) -> :not_configured
          mapped? -> :strategy_l1
          true -> :asset_turnover
        end,
      requires_rebalance?: requires_rebalance?,
      max_delta_pct:
        (all_assets ++ strategy_weights)
        |> Enum.map(fn
          %{delta_pct: nil} -> Decimal.new("0")
          %{delta_pct: delta_pct} -> Money.abs(delta_pct)
        end)
        |> Enum.max(fn -> Decimal.new("0") end),
      warnings: warnings,
      execution_allowed: false,
      generated_at: DateTime.utc_now() |> DateTime.truncate(:second)
    }
  end

  defp action(delta_pct, band) do
    abs_delta = Money.abs(delta_pct)

    cond do
      Money.gt?(delta_pct, band) -> "buy"
      Money.lt?(delta_pct, Money.neg(band)) -> "sell"
      Money.gt?(abs_delta, band) -> if(Money.positive?(delta_pct), do: "buy", else: "sell")
      true -> "hold"
    end
  end

  defp estimated_value(delta_pct, total_value) do
    Money.mult(Money.div(delta_pct, 100), total_value)
  end

  defp estimated_quantity(_delta_pct, _total_value, nil), do: nil

  defp estimated_quantity(delta_pct, total_value, price) do
    if Money.zero?(price) do
      nil
    else
      value = estimated_value(delta_pct, total_value)
      Money.safe_div(Money.abs(value), price, Decimal.new("0"))
    end
  end

  defp turnover_pct(rows) do
    rows
    |> Enum.map(&Money.abs(&1.delta_pct))
    |> Money.sum()
    |> Money.div(2)
  end

  defp decimal_pct(fraction) when is_number(fraction) do
    fraction
    |> Kernel.*(100)
    |> Decimal.from_float()
    |> Decimal.round(6)
  end

  defp decimal_pct(%Decimal{} = value), do: value

  defp decimal_to_float(%Decimal{} = value), do: Decimal.to_float(value)
  defp decimal_to_float(value) when is_number(value), do: value * 1.0
  defp decimal_to_float(_), do: 0.0

  defp maybe_warning(warnings, true, code), do: [code | warnings]
  defp maybe_warning(warnings, false, _code), do: warnings
end
