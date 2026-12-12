defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.LinearAlgebra do
  @moduledoc """
  Álgebra lineal densa mínima para el solver de referencia.

  Es una frontera numérica explícita: recibe y devuelve `float`. El dominio
  conserva `Decimal`; la conversión ocurre solo al construir el problema y al
  leer la solución, con tolerancias documentadas.
  """

  @default_tolerance 1.0e-10

  def zeros(rows, cols), do: List.duplicate(List.duplicate(0.0, cols), rows)

  def indices(first, last) when first > last, do: []
  def indices(first, last), do: Enum.to_list(first..last)

  def identity(n) do
    for row <- 0..(n - 1) do
      for col <- 0..(n - 1), do: if(row == col, do: 1.0, else: 0.0)
    end
  end

  def transpose(matrix), do: matrix |> Enum.zip() |> Enum.map(&Tuple.to_list/1)

  def mat_vec(matrix, vector) do
    Enum.map(matrix, fn row ->
      row
      |> Enum.zip(vector)
      |> Enum.reduce(0.0, fn {a, b}, acc -> acc + a * b end)
    end)
  end

  def dot(left, right) do
    left
    |> Enum.zip(right)
    |> Enum.reduce(0.0, fn {a, b}, acc -> acc + a * b end)
  end

  def norm(vector), do: :math.sqrt(dot(vector, vector))

  def max_abs(vector) when is_list(vector) do
    vector
    |> Enum.map(&abs/1)
    |> Enum.max(fn -> 0.0 end)
  end

  def all_finite?(matrix) when is_list(matrix) do
    Enum.all?(matrix, fn
      row when is_list(row) -> Enum.all?(row, &finite?/1)
      value -> finite?(value)
    end)
  end

  defp finite?(value) when is_float(value), do: value == value and abs(value) < 1.0e308
  defp finite?(value) when is_integer(value), do: true
  defp finite?(_), do: false

  @doc "Resuelve `A x = b` por eliminación gaussiana con pivoteo parcial."
  def solve(matrix, vector, tolerance \\ @default_tolerance) do
    n = length(matrix)

    cond do
      n == 0 or length(vector) != n ->
        {:error, :dimension_mismatch}

      Enum.any?(matrix, &(length(&1) != n)) ->
        {:error, :not_square}

      not all_finite?(matrix) or not all_finite?([vector]) ->
        {:error, :non_finite_input}

      true ->
        augmented = Enum.zip(matrix, vector) |> Enum.map(fn {row, value} -> row ++ [value] end)

        case gaussian_elimination(augmented, n, tolerance) do
          {:ok, eliminated} -> back_substitution(eliminated, n, tolerance)
          error -> error
        end
    end
  end

  defp gaussian_elimination(augmented, n, tolerance) do
    Enum.reduce_while(0..(n - 1), {:ok, augmented}, fn col, {:ok, matrix} ->
      {pivot_row, pivot_value} =
        col..(n - 1)
        |> Enum.map(fn row -> {row, abs(Enum.at(Enum.at(matrix, row), col))} end)
        |> Enum.max_by(fn {_row, value} -> value end, fn -> {col, 0.0} end)

      if pivot_value <= tolerance do
        {:halt, {:error, :singular_matrix}}
      else
        matrix = swap_rows(matrix, col, pivot_row)

        matrix =
          Enum.reduce(indices(col + 1, n - 1), matrix, fn row, matrix ->
            pivot = Enum.at(Enum.at(matrix, col), col)
            factor = Enum.at(Enum.at(matrix, row), col) / pivot

            if abs(factor) <= tolerance do
              matrix
            else
              replace_row(
                matrix,
                row,
                subtract_scaled(Enum.at(matrix, row), Enum.at(matrix, col), factor)
              )
            end
          end)

        {:cont, {:ok, matrix}}
      end
    end)
  end

  defp back_substitution(matrix, n, tolerance) do
    solution =
      (n - 1)..0//-1
      |> Enum.reduce_while([], fn row, acc ->
        coefficients = Enum.at(matrix, row)
        rhs = Enum.at(coefficients, n)

        sum =
          coefficients
          |> Enum.take(n)
          |> Enum.with_index()
          |> Enum.reduce(0.0, fn {coefficient, col}, sum ->
            if col > row do
              sum + coefficient * Enum.at(acc, col - row - 1)
            else
              sum
            end
          end)

        pivot = Enum.at(coefficients, row)

        if abs(pivot) <= tolerance do
          {:halt, {:error, :singular_matrix}}
        else
          {:cont, [(rhs - sum) / pivot | acc]}
        end
      end)

    case solution do
      {:error, reason} -> {:error, reason}
      values -> {:ok, values}
    end
  end

  defp swap_rows(matrix, left, right) when left == right, do: matrix

  defp swap_rows(matrix, left, right) do
    matrix
    |> List.replace_at(left, Enum.at(matrix, right))
    |> List.replace_at(right, Enum.at(matrix, left))
  end

  defp replace_row(matrix, index, row), do: List.replace_at(matrix, index, row)

  defp subtract_scaled(row, pivot_row, factor) do
    row
    |> Enum.zip(pivot_row)
    |> Enum.map(fn {value, pivot_value} -> value - factor * pivot_value end)
  end

  @doc "Comprueba simetría con tolerancia."
  def symmetric?(matrix, tolerance \\ 1.0e-9) do
    n = length(matrix)

    n == 0 or
      (Enum.all?(matrix, &(length(&1) == n)) and
         Enum.all?(0..(n - 1), fn row ->
           Enum.all?(0..(n - 1), fn col ->
             abs(Enum.at(Enum.at(matrix, row), col) - Enum.at(Enum.at(matrix, col), row)) <=
               tolerance
           end)
         end))
  end

  @doc "Comprueba semidefinición positiva con descomposición LDLᵀ."
  def positive_semidefinite?(matrix, tolerance \\ 1.0e-9) do
    if symmetric?(matrix, tolerance) do
      n = length(matrix)
      ldl = zeros(n, n)
      diagonal = List.duplicate(0.0, n)

      result =
        Enum.reduce_while(0..(n - 1), {:ok, ldl, diagonal}, fn j, {:ok, ldl, diagonal} ->
          d =
            Enum.reduce(indices(0, j - 1), Enum.at(matrix, j) |> Enum.at(j), fn k, acc ->
              acc -
                Enum.at(Enum.at(ldl, j), k) * Enum.at(Enum.at(ldl, j), k) * Enum.at(diagonal, k)
            end)

          cond do
            d < -tolerance ->
              {:halt, :negative}

            true ->
              diagonal = List.replace_at(diagonal, j, if(abs(d) <= tolerance, do: 0.0, else: d))
              ldl = List.replace_at(ldl, j, List.replace_at(Enum.at(ldl, j), j, 1.0))

              ldl =
                Enum.reduce(indices(j + 1, n - 1), ldl, fn i, ldl ->
                  numerator =
                    Enum.reduce(indices(0, j - 1), Enum.at(Enum.at(matrix, i), j), fn k, acc ->
                      acc -
                        Enum.at(Enum.at(ldl, i), k) * Enum.at(Enum.at(ldl, j), k) *
                          Enum.at(diagonal, k)
                    end)

                  value =
                    if Enum.at(diagonal, j) == 0.0,
                      do: 0.0,
                      else: numerator / Enum.at(diagonal, j)

                  List.replace_at(ldl, i, List.replace_at(Enum.at(ldl, i), j, value))
                end)

              {:cont, {:ok, ldl, diagonal}}
          end
        end)

      case result do
        {:ok, _ldl, _diagonal} -> true
        :negative -> false
      end
    else
      false
    end
  end
end
