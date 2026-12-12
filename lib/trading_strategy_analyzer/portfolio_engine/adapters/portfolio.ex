defmodule TradingStrategyAnalyzer.PortfolioEngine.Adapters.Portfolio do
  @moduledoc """
  Adaptador de entrada del portafolio actual.

  Convierte el portafolio externo (posiciones, efectivo y pesos actuales por
  estrategia) a tres estructuras neutrales:

  - un mapa de portafolio con `id`, `name` y `base_currency`;
  - una valuación con filas por activo, efectivo, invertido y valor total;
  - un mapa de pesos actuales por estrategia expresado en fracciones.

  El motor no consulta precios ni bases de datos: todo llega por este
  adaptador. Si en el futuro se conecta un proveedor de mercado, solo se
  sustituye la fuente de `price`, `value` o `quantity`; el núcleo no cambia.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Adapters.Helpers
  alias TradingStrategyAnalyzer.PortfolioEngine.Support.Money

  @doc """
  Normaliza un portafolio externo.

  Formato esperado:

      %{
        "id" => "portfolio-1",
        "name" => "Cartera demo",
        "base_currency" => "USD",
        "cash" => "10000",
        "positions" => [
          %{
            "asset_id" => "BTCUSDT",
            "symbol" => "BTCUSDT",
            "name" => "Bitcoin",
            "quantity" => "0.5",
            "price" => "60000"
          }
        ],
        "strategy_weights" => %{"momentum" => "40", "reversion" => "60"}
      }

  `positions` puede usar `value` directamente o `quantity * price`.
  `strategy_weights` acepta porcentajes (0–100) o fracciones (0–1); si se
  omiten, el motor informa `:no_current_strategy_mapping` y no infiere pesos.
  """
  def load(raw) when is_map(raw) do
    with {:ok, id} <- fetch_id(raw),
         {:ok, cash} <- Helpers.decimal(Helpers.get(raw, :cash, "0"), :portfolio_cash),
         {:ok, rows} <- load_positions(Helpers.get(raw, :positions, []), cash),
         {:ok, current_strategy_weights} <-
           load_current_weights(Helpers.get(raw, :strategy_weights)) do
      invested = rows |> Enum.map(& &1.value) |> Money.sum()
      total = Money.add(cash, invested)

      rows =
        rows
        |> Enum.map(fn row ->
          Map.put(row, :weight, Money.pct(row.value, total))
        end)
        |> Enum.sort_by(& &1.asset_id)

      portfolio = %{
        id: id,
        name: Helpers.get(raw, :name) || id,
        base_currency: Helpers.get(raw, :base_currency, "USD") |> to_string()
      }

      valuation = %{
        rows: rows,
        cash: cash,
        invested: invested,
        total_value: total
      }

      {:ok, portfolio, valuation, current_strategy_weights}
    end
  end

  def load(_raw), do: {:error, :portfolio_must_be_a_map}

  defp fetch_id(raw) do
    case Helpers.get(raw, :id) do
      nil -> {:error, {:missing_field, :portfolio_id}}
      value -> {:ok, Helpers.id(value)}
    end
  end

  defp load_positions(positions, _cash) when is_list(positions) do
    positions
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {position, index}, {:ok, rows} ->
      case load_position(position, index) do
        {:ok, row} -> {:cont, {:ok, [row | rows]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, rows} -> {:ok, Enum.reverse(rows)}
      error -> error
    end
  end

  defp load_positions(nil, _cash), do: {:ok, []}
  defp load_positions(_positions, _cash), do: {:error, :positions_must_be_a_list}

  defp load_position(position, index) when is_map(position) do
    asset_id = Helpers.get(position, :asset_id)

    if is_nil(asset_id) do
      {:error, {:missing_field, {:position_asset_id, index}}}
    else
      with {:ok, value} <- position_value(position, index),
           {:ok, price} <-
             Helpers.decimal_or_nil(Helpers.get(position, :price), {:position_price, index}),
           {:ok, quantity} <-
             Helpers.decimal_or_nil(Helpers.get(position, :quantity), {:position_quantity, index}) do
        {:ok,
         %{
           asset_id: Helpers.id(asset_id),
           symbol: Helpers.get(position, :symbol) || Helpers.id(asset_id),
           name:
             Helpers.get(position, :name) || Helpers.get(position, :symbol) ||
               Helpers.id(asset_id),
           price: price,
           quantity: quantity,
           value: value
         }}
      end
    end
  end

  defp load_position(_position, index), do: {:error, {:invalid_position, index}}

  defp position_value(position, index) do
    case Helpers.get(position, :value) do
      nil ->
        quantity = Helpers.get(position, :quantity)
        price = Helpers.get(position, :price)

        with {:ok, quantity} <- Helpers.decimal(quantity, {:position_quantity, index}),
             {:ok, price} <- Helpers.decimal(price, {:position_price, index}) do
          {:ok, Money.mult(quantity, price)}
        end

      value ->
        Helpers.decimal(value, {:position_value, index})
    end
  end

  defp load_current_weights(nil), do: {:ok, nil}

  defp load_current_weights(weights) when is_map(weights) and map_size(weights) == 0,
    do: {:ok, nil}

  defp load_current_weights(weights) when is_map(weights) do
    Helpers.weights_as_fractions(weights)
  end

  defp load_current_weights(_weights), do: {:error, :strategy_weights_must_be_a_map}
end
