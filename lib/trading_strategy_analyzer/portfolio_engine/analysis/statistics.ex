defmodule TradingStrategyAnalyzer.PortfolioEngine.Analysis.Statistics do
  @moduledoc """
  Estadística de retornos para el problema de optimización.

  Alinea las series por fecha común, calcula media y covarianza muestral y las
  anualiza. No rellena fechas faltantes: si la intersección es insuficiente,
  devuelve un error explícito. La matriz se valida como simétrica y
  semidefinida positiva.

  Los retornos de entrada son fracciones (`0.01` = 1 %). Las medias y la
  covarianza de salida están anualizadas en fracciones.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.LinearAlgebra

  @default_periods_per_year 252

  @doc """
  Alinea los retornos de varios perfiles.

  Cada perfil debe exponer `return_series` como `[{DateTime.t(), Decimal.t()}]`.
  """
  def align_returns(profiles, opts \\ []) do
    min_observations = Keyword.get(opts, :min_observations, 20)
    periods_per_year = Keyword.get(opts, :periods_per_year, @default_periods_per_year)
    series_key = Keyword.get(opts, :series_key, :return_series)

    series =
      Enum.map(profiles, fn profile ->
        selected = Map.get(profile, series_key)

        returns =
          if is_list(selected) and selected != [], do: selected, else: profile.return_series || []

        %{
          id: profile.id,
          by_date: Map.new(returns, fn {date, value} -> {date, value} end),
          dates: MapSet.new(returns, fn {date, _} -> date end)
        }
      end)

    common_dates =
      series
      |> Enum.map(& &1.dates)
      |> Enum.reduce(nil, fn dates, acc ->
        if is_nil(acc), do: dates, else: MapSet.intersection(acc, dates)
      end)
      |> case do
        nil -> MapSet.new()
        dates -> dates
      end
      |> Enum.sort_by(&DateTime.to_unix/1)

    cond do
      length(series) == 0 ->
        {:error, :no_series}

      length(common_dates) < min_observations ->
        {:error,
         {:insufficient_overlap,
          %{
            observations: length(common_dates),
            required: min_observations,
            series:
              Enum.map(series, fn item -> %{id: item.id, dates: MapSet.size(item.dates)} end)
          }}}

      true ->
        vectors =
          Enum.map(common_dates, fn date ->
            Enum.map(series, fn item ->
              item.by_date
              |> Map.fetch!(date)
              |> decimal_to_float()
            end)
          end)

        means = means(vectors)
        covariance = covariance(vectors, means)

        annualized_means = Enum.map(means, &(&1 * periods_per_year))

        annualized_covariance =
          Enum.map(covariance, fn row -> Enum.map(row, &(&1 * periods_per_year)) end)

        cond do
          not LinearAlgebra.symmetric?(annualized_covariance) ->
            {:error, :covariance_not_symmetric}

          not LinearAlgebra.positive_semidefinite?(annualized_covariance) ->
            {:error, :covariance_not_psd}

          true ->
            {:ok,
             %{
               ids: Enum.map(series, & &1.id),
               dates: common_dates,
               observations: length(common_dates),
               periods_per_year: periods_per_year,
               means: annualized_means,
               covariance: annualized_covariance,
               method: "sample_covariance_annualized",
               units: :fraction_per_year,
               coverage: %{
                 first: List.first(common_dates),
                 last: List.last(common_dates)
               }
             }}
        end
    end
  end

  @doc "Media aritmética de una lista de floats."
  def mean([]), do: 0.0
  def mean(values), do: Enum.sum(values) / length(values)

  @doc "Desviación estándar poblacional de una lista de floats."
  def stdev([]), do: 0.0
  def stdev(values), do: values |> variance() |> :math.sqrt()

  def variance([]), do: 0.0

  def variance(values) do
    average = mean(values)
    values |> Enum.map(fn value -> (value - average) * (value - average) end) |> mean()
  end

  @doc "Volatilidad anualizada en porcentaje a partir de retornos fraccionarios."
  def annualized_volatility_pct(returns, periods_per_year \\ @default_periods_per_year) do
    returns
    |> Enum.map(&(&1 |> return_value() |> decimal_to_float()))
    |> stdev()
    |> Kernel.*(:math.sqrt(periods_per_year))
    |> Kernel.*(100.0)
  end

  @doc "Divide una serie temporal en in-sample y out-of-sample."
  def split_returns(returns, ratio \\ 0.8) when is_list(returns) do
    count = length(returns)
    split = min(max(round(count * ratio), 1), max(count - 1, 1))
    {Enum.take(returns, split), Enum.drop(returns, split)}
  end

  @doc "Resumen anualizado de una serie de retornos fraccionarios."
  def summarize_returns(returns, periods_per_year \\ @default_periods_per_year) do
    values = Enum.map(returns, &(&1 |> return_value() |> decimal_to_float()))

    %{
      observations: length(values),
      mean_annualized: mean(values) * periods_per_year,
      volatility_annualized: stdev(values) * :math.sqrt(periods_per_year),
      max_drawdown_pct: max_drawdown_pct(values)
    }
  end

  @doc "Convierte una serie de valores de equity en retornos fraccionarios por fecha."
  def equity_to_returns(equity_curve) when is_list(equity_curve) do
    equity_curve
    |> Enum.map(fn point ->
      with {:ok, date} <- parse_datetime(Map.get(point, "time") || Map.get(point, :time)),
           {:ok, value} <- to_decimal(Map.get(point, "value") || Map.get(point, :value)) do
        {date, value}
      else
        _ -> nil
      end
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.sort_by(&(&1 |> elem(0) |> DateTime.to_unix()))
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [{date, previous}, {_next_date, current}] ->
      previous_float = decimal_to_float(previous)
      current_float = decimal_to_float(current)

      return =
        if previous_float == 0.0, do: 0.0, else: (current_float - previous_float) / previous_float

      {date, Decimal.from_float(return)}
    end)
  end

  def equity_to_returns(_), do: []

  def decimal_to_float(%Decimal{} = value), do: Decimal.to_float(value)
  def decimal_to_float(value) when is_integer(value), do: value * 1.0
  def decimal_to_float(value) when is_float(value), do: value

  def decimal_to_float(value) when is_binary(value) do
    case Decimal.parse(value) do
      {decimal, ""} -> Decimal.to_float(decimal)
      _ -> 0.0
    end
  end

  def decimal_to_float(_), do: 0.0

  defp return_value({_date, value}), do: value
  defp return_value(value), do: value

  defp means(vectors) do
    n = length(vectors)
    width = vectors |> List.first() |> length()

    for column <- 0..(width - 1) do
      vectors
      |> Enum.map(&Enum.at(&1, column))
      |> Enum.sum()
      |> Kernel./(n)
    end
  end

  defp covariance(vectors, means) do
    n = length(vectors)
    width = length(means)
    denominator = max(n - 1, 1)

    for row <- 0..(width - 1) do
      for column <- 0..(width - 1) do
        vectors
        |> Enum.map(fn vector ->
          (Enum.at(vector, row) - Enum.at(means, row)) *
            (Enum.at(vector, column) - Enum.at(means, column))
        end)
        |> Enum.sum()
        |> Kernel./(denominator)
      end
    end
  end

  defp parse_datetime(%DateTime{} = value), do: {:ok, value}

  defp parse_datetime(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> {:ok, datetime}
      _ -> :error
    end
  end

  defp parse_datetime(_), do: :error

  defp max_drawdown_pct([]), do: 0.0

  defp max_drawdown_pct(returns) do
    {_value, _peak, worst} =
      Enum.reduce(returns, {1.0, 1.0, 0.0}, fn return, {value, peak, worst} ->
        value = value * (1.0 + return)
        peak = max(peak, value)
        drawdown = if peak > 0.0, do: (value - peak) / peak * 100.0, else: 0.0
        {value, peak, min(worst, drawdown)}
      end)

    abs(worst)
  end

  defp to_decimal(%Decimal{} = value), do: {:ok, value}
  defp to_decimal(value) when is_integer(value), do: {:ok, Decimal.new(value)}
  defp to_decimal(value) when is_float(value), do: {:ok, Decimal.from_float(value)}

  defp to_decimal(value) when is_binary(value) do
    case Decimal.parse(value) do
      {decimal, ""} -> {:ok, decimal}
      _ -> :error
    end
  end

  defp to_decimal(_), do: :error
end
