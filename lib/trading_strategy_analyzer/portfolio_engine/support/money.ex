defmodule TradingStrategyAnalyzer.PortfolioEngine.Support.Money do
  @moduledoc """
  Utilidades financieras basadas en `Decimal`.

  Todas las operaciones monetarias del sistema pasan por este módulo para
  garantizar precisión decimal y evitar el uso de punto flotante en el dominio.

  `new/1` convierte `nil` en cero para simplificar cálculos de presentación;
  los módulos que necesiten distinguir un dato ausente deben comprobar `nil`
  antes de llamar. Las divisiones que puedan tener divisor cero deben usar
  `safe_div/3`.
  """
  import Kernel, except: [abs: 1, div: 2, max: 2, min: 2, round: 1]

  alias Decimal, as: D

  @type value :: Decimal.t() | integer() | float() | String.t() | nil

  def zero, do: D.new("0")
  def one, do: D.new("1")
  def hundred, do: D.new("100")

  @doc "Convierte cualquier valor numérico a Decimal."
  @spec new(value) :: D.t()
  def new(nil), do: zero()
  def new(%D{} = value), do: value
  def new(value) when is_integer(value), do: D.new(value)
  def new(value) when is_float(value), do: D.from_float(value)

  def new(value) when is_binary(value) do
    case parse(value) do
      {:ok, decimal} -> decimal
      {:error, _reason} -> raise ArgumentError, "valor monetario inválido: #{inspect(value)}"
    end
  end

  @spec parse(value) :: {:ok, D.t()} | {:error, term()}
  @doc """
  Convierte un valor a Decimal sin lanzar.

      iex> TradingStrategyAnalyzer.PortfolioEngine.Support.Money.parse("12.5")
      {:ok, Decimal.new("12.5")}
      iex> TradingStrategyAnalyzer.PortfolioEngine.Support.Money.parse("abc")
      {:error, {:invalid_number, "abc"}}
  """
  def parse(nil), do: {:error, nil}
  def parse(%D{} = value), do: {:ok, value}
  def parse(value) when is_integer(value), do: {:ok, D.new(value)}
  def parse(value) when is_float(value), do: {:ok, D.from_float(value)}

  def parse(value) when is_binary(value) do
    case D.parse(value) do
      {decimal, ""} -> {:ok, decimal}
      _ -> {:error, {:invalid_number, value}}
    end
  end

  def parse(value), do: {:error, {:invalid_number, value}}

  @spec add(value, value) :: D.t()
  @doc """
  Suma dos valores como Decimal.

      iex> TradingStrategyAnalyzer.PortfolioEngine.Support.Money.add("1.5", "2.5")
      Decimal.new("4.0")
  """
  def add(a, b), do: D.add(new(a), new(b))
  @spec sub(value, value) :: D.t()
  def sub(a, b), do: D.sub(new(a), new(b))
  @spec mult(value, value) :: D.t()
  def mult(a, b), do: D.mult(new(a), new(b))
  @spec abs(value) :: D.t()
  def abs(value), do: D.abs(new(value))
  @spec neg(value) :: D.t()
  def neg(value), do: D.negate(new(value))

  @spec div(value, value) :: D.t() | nil
  def div(_a, b) when is_nil(b), do: nil

  def div(a, b) do
    if zero?(b) do
      raise ArgumentError, "división por cero"
    else
      D.div(new(a), new(b))
    end
  end

  @doc "División segura: devuelve `default` cuando el divisor es cero."
  def safe_div(a, b, default \\ nil) do
    if zero?(b), do: default, else: div(a, b)
  end

  def pct(part, whole) do
    case safe_div(part, whole) do
      nil -> zero()
      ratio -> mult(ratio, hundred())
    end
  end

  def change_pct(from, to) do
    case safe_div(sub(to, from), from) do
      nil -> zero()
      ratio -> mult(ratio, hundred())
    end
  end

  def sum(values) when is_list(values) do
    Enum.reduce(values, zero(), &add(&2, &1))
  end

  def max(a, b), do: if(D.compare(new(a), new(b)) == :gt, do: new(a), else: new(b))
  def min(a, b), do: if(D.compare(new(a), new(b)) == :lt, do: new(a), else: new(b))

  def clamp(value, min_value, max_value) do
    value
    |> new()
    |> then(&max(&1, min_value))
    |> then(&min(&1, max_value))
  end

  def round(value, places \\ 2), do: D.round(new(value), places)

  def zero?(value), do: D.compare(new(value), zero()) == :eq
  def positive?(value), do: D.compare(new(value), zero()) == :gt
  def negative?(value), do: D.compare(new(value), zero()) == :lt

  def eq?(a, b), do: D.compare(new(a), new(b)) == :eq
  def gt?(a, b), do: D.compare(new(a), new(b)) == :gt
  def lt?(a, b), do: D.compare(new(a), new(b)) == :lt
  def gte?(a, b), do: D.compare(new(a), new(b)) in [:gt, :eq]
  def lte?(a, b), do: D.compare(new(a), new(b)) in [:lt, :eq]

  @doc "Formatea un decimal con separador de miles y decimales fijos."
  def format(value, opts \\ []) do
    places = Keyword.get(opts, :places, 2)
    separator = Keyword.get(opts, :separator, ",")
    decimal_separator = Keyword.get(opts, :decimal_separator, ".")

    rounded = round(value, places)
    formatted = rounded |> D.to_string(:normal) |> ensure_decimals(places)

    {integer, decimals} =
      case String.split(formatted, ".") do
        [integer] -> {integer, String.duplicate("0", places)}
        [integer, decimals] -> {integer, String.pad_trailing(decimals, places, "0")}
      end

    grouped =
      integer
      |> String.reverse()
      |> String.replace(~r/(\d{3})(?=\d)/, "\\1#{separator}")
      |> String.reverse()

    if places > 0 do
      grouped <> decimal_separator <> String.slice(decimals, 0, places)
    else
      grouped
    end
  end

  def format_currency(value, currency \\ "USD", opts \\ []) do
    symbol =
      case currency do
        "USD" -> "$"
        "EUR" -> "€"
        "GBP" -> "£"
        other -> other <> " "
      end

    symbol <> format(value, opts)
  end

  def to_float(nil), do: 0.0
  def to_float(%D{} = value), do: D.to_float(value)
  def to_float(value), do: value |> new() |> to_float()

  defp ensure_decimals(string, places) when places <= 0, do: string

  defp ensure_decimals(string, places) do
    case String.split(string, ".") do
      [_] -> string <> "." <> String.duplicate("0", places)
      _ -> string
    end
  end
end
