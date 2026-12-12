defmodule TradingStrategyAnalyzer.PortfolioEngine.Adapters.Helpers do
  @moduledoc """
  Utilidades compartidas por los adaptadores de entrada.

  Los adaptadores aceptan mapas con claves string o átomo y convierten los
  valores externos (JSON) a los tipos del dominio: `Decimal`, `DateTime`,
  `Date` y átomos de un vocabulario cerrado.

  Este módulo no conoce el motor lógico ni el solver. Su única responsabilidad
  es normalizar y validar datos de entrada para que el núcleo reciba siempre la
  misma forma.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Support.Money

  @doc "Obtiene una clave de un mapa aceptando átomos o strings."
  def get(map, key, default \\ nil)

  def get(map, key, default) when is_map(map) do
    cond do
      Map.has_key?(map, key) ->
        Map.get(map, key)

      is_atom(key) ->
        Map.get(map, Atom.to_string(key), default)

      is_binary(key) ->
        try do
          atom = String.to_existing_atom(key)
          Map.get(map, atom, default)
        rescue
          ArgumentError -> default
        end

      true ->
        default
    end
  end

  def get(_value, _key, default), do: default

  @doc "Convierte un identificador externo a string estable."
  def id(nil), do: nil
  def id(value) when is_binary(value), do: value
  def id(value) when is_atom(value), do: Atom.to_string(value)
  def id(value) when is_integer(value), do: Integer.to_string(value)
  def id(value), do: to_string(value)

  @doc "Convierte un valor a Decimal o devuelve un error de campo."
  def decimal(value, field) do
    case Money.parse(value) do
      {:ok, decimal} -> {:ok, decimal}
      {:error, _} -> {:error, {:invalid_number, field, value}}
    end
  end

  @doc "Convierte un valor opcional a Decimal. `nil` sigue siendo `nil`."
  def decimal_or_nil(nil, _field), do: {:ok, nil}

  def decimal_or_nil("", _field), do: {:ok, nil}

  def decimal_or_nil(value, field), do: decimal(value, field)

  @doc "Convierte un entero opcional."
  def integer(nil, _field), do: {:ok, nil}
  def integer("", _field), do: {:ok, nil}
  def integer(value, _field) when is_integer(value), do: {:ok, value}

  def integer(value, field) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> {:ok, integer}
      _ -> {:error, {:invalid_integer, field, value}}
    end
  end

  def integer(value, field), do: {:error, {:invalid_integer, field, value}}

  @doc "Convierte una fecha/hora ISO 8601 a `DateTime` UTC."
  def datetime(nil, _field), do: {:ok, nil}
  def datetime(%DateTime{} = value, _field), do: {:ok, DateTime.truncate(value, :second)}

  def datetime(%NaiveDateTime{} = value, field) do
    case DateTime.from_naive(value, "Etc/UTC") do
      {:ok, datetime} -> {:ok, DateTime.truncate(datetime, :second)}
      _ -> {:error, {:invalid_datetime, field, value}}
    end
  end

  def datetime(%Date{} = value, _field) do
    {:ok, DateTime.new!(value, ~T[00:00:00], "Etc/UTC")}
  end

  def datetime(value, field) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} ->
        {:ok, DateTime.truncate(datetime, :second)}

      _ ->
        case Date.from_iso8601(value) do
          {:ok, date} -> datetime(date, field)
          _ -> {:error, {:invalid_datetime, field, value}}
        end
    end
  end

  def datetime(value, field), do: {:error, {:invalid_datetime, field, value}}

  @doc "Convierte una fecha ISO 8601 a `Date`."
  def date(nil, _field), do: {:ok, nil}
  def date(%Date{} = value, _field), do: {:ok, value}

  def date(%DateTime{} = value, _field), do: {:ok, DateTime.to_date(value)}

  def date(value, field) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} ->
        {:ok, date}

      _ ->
        case datetime(value, field) do
          {:ok, %DateTime{} = datetime} -> {:ok, DateTime.to_date(datetime)}
          other -> other
        end
    end
  end

  def date(value, field), do: {:error, {:invalid_date, field, value}}

  @doc "Normaliza un valor de un vocabulario cerrado."
  def enum(nil, _mapping, default), do: {:ok, default}

  def enum(value, mapping, default) do
    normalized = value |> to_string() |> String.downcase()

    case Enum.find(mapping, fn {external, _internal} -> external == normalized end) do
      {_external, internal} -> {:ok, internal}
      nil -> {:ok, default}
    end
  end

  @doc "Normaliza un vocabulario cerrado y falla si el valor no pertenece."
  def strict_enum(nil, _mapping, default), do: {:ok, default}

  def strict_enum(value, mapping, _default) do
    normalized = value |> to_string() |> String.downcase()

    case Enum.find(mapping, fn {external, _internal} -> external == normalized end) do
      {_external, internal} -> {:ok, internal}
      nil -> {:error, {:invalid_enum, value, Enum.map(mapping, &elem(&1, 0))}}
    end
  end

  @doc "Infiere si un mapa de pesos viene en fracción (0–1) o porcentaje (0–100)."
  def weights_as_fractions(weights) when is_map(weights) do
    values =
      Enum.map(weights, fn {_key, value} ->
        case Money.parse(value) do
          {:ok, decimal} -> decimal
          _ -> nil
        end
      end)

    cond do
      values == [] ->
        {:ok, %{}}

      Enum.any?(values, &is_nil/1) ->
        {:error, :invalid_strategy_weights}

      Enum.all?(values, &(Money.gte?(&1, 0) and Money.lte?(&1, 1))) ->
        total = Money.sum(values)

        if Money.lte?(total, Decimal.new("1.0000001")) do
          {:ok, Map.new(weights, fn {key, value} -> {id(key), Money.new(value)} end)}
        else
          {:error, {:strategy_weights_exceed_100, Money.mult(total, 100)}}
        end

      Enum.all?(values, &(Money.gte?(&1, 0) and Money.lte?(&1, 100))) ->
        normalized =
          Map.new(weights, fn {key, value} ->
            {id(key), Money.div(Money.new(value), 100)}
          end)

        total = normalized |> Map.values() |> Money.sum()

        if Money.lte?(total, Decimal.new("1.0000001")) do
          {:ok, normalized}
        else
          {:error, {:strategy_weights_exceed_100, total}}
        end

      true ->
        {:error, :invalid_strategy_weights}
    end
  end

  def weights_as_fractions(_), do: {:error, :invalid_strategy_weights}
end
