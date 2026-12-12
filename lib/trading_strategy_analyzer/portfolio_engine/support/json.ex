defmodule TradingStrategyAnalyzer.PortfolioEngine.Support.JSON do
  @moduledoc "Saneamiento de estructuras de dominio para almacenamiento JSONB."

  def sanitize(%Decimal{} = value), do: Decimal.to_string(value)
  def sanitize(%DateTime{} = value), do: DateTime.to_iso8601(value)
  def sanitize(%NaiveDateTime{} = value), do: NaiveDateTime.to_iso8601(value)
  def sanitize(%Date{} = value), do: Date.to_iso8601(value)
  def sanitize(%Time{} = value), do: Time.to_iso8601(value)

  def sanitize(value) when is_atom(value) and not is_boolean(value) and not is_nil(value),
    do: Atom.to_string(value)

  def sanitize(value) when is_tuple(value), do: value |> Tuple.to_list() |> sanitize()
  def sanitize(value) when is_list(value), do: Enum.map(value, &sanitize/1)

  def sanitize(value) when is_map(value) and not is_struct(value) do
    Map.new(value, fn {key, val} -> {sanitize_key(key), sanitize(val)} end)
  end

  def sanitize(%_{} = struct) do
    struct
    |> Map.from_struct()
    |> sanitize()
  end

  def sanitize(value), do: value

  defp sanitize_key(key) when is_binary(key), do: key
  defp sanitize_key(key) when is_atom(key), do: Atom.to_string(key)
  defp sanitize_key(key) when is_integer(key) or is_float(key), do: to_string(key)

  defp sanitize_key(key) when is_tuple(key) do
    key
    |> Tuple.to_list()
    |> Enum.map_join(":", &sanitize_key/1)
  end

  defp sanitize_key(key), do: inspect(key)
end
