defmodule TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.Solver do
  @moduledoc """
  Puerto de optimización y registro de backends.

  El dominio solo conoce `Problem` y `Solution`. El backend se selecciona por
  configuración. Si el backend solicitado no está disponible, se usa el fallback
  configurado y se registra `fallback_used`; si tampoco hay backend disponible,
  el resultado es `:unsupported` y la capa de decisión se abstiene en lugar de
  inventar pesos.

  No se declara soporte LP/QP/MILP por suposición: cada adaptador publica sus
  capacidades y el invocador puede consultarlas antes de formular el problema.
  """

  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.{Problem, Solution}
  alias TradingStrategyAnalyzer.PortfolioEngine.Core.Optimization.Solvers.ReferenceQp

  @callback capabilities() :: map()
  @callback solve(Problem.t(), keyword()) :: {:ok, Solution.t()} | {:error, term()}

  @default_backend ReferenceQp
  @backends [ReferenceQp]

  def solve(problem, opts \\ [])

  def solve(%Problem{} = problem, opts) do
    requested_backend = backend(opts)
    backend = resolve_backend(requested_backend)
    fell_back? = backend != requested_backend

    with :ok <- Problem.validate(problem),
         :ok <- ensure_backend(backend) do
      started = System.monotonic_time(:millisecond)

      result =
        try do
          backend.solve(problem, Keyword.delete(opts, :backend))
        rescue
          error ->
            {:ok,
             %Solution{
               status: :error,
               solver: backend_metadata(backend),
               diagnostics: %{
                 phase: :exception,
                 exception: Exception.message(error),
                 stacktrace: Exception.format_stacktrace(__STACKTRACE__)
               }
             }}
        catch
          kind, reason ->
            {:ok,
             %Solution{
               status: :error,
               solver: backend_metadata(backend),
               diagnostics: %{phase: :caught, kind: kind, reason: inspect(reason)}
             }}
        end

      elapsed = System.monotonic_time(:millisecond) - started

      metadata =
        backend_metadata(backend)
        |> Map.put(:requested_backend, inspect(requested_backend))
        |> Map.put(:fallback_used, fell_back?)

      case result do
        {:ok, %Solution{} = solution} ->
          {:ok,
           %{
             solution
             | solver: Map.merge(metadata, Map.get(solution, :solver, %{})),
               diagnostics: Map.put(solution.diagnostics, :elapsed_ms, elapsed)
           }}

        {:error, reason} ->
          {:ok,
           %Solution{
             status: normalize_error(reason),
             solver: metadata,
             diagnostics: %{phase: :backend_error, reason: inspect(reason), elapsed_ms: elapsed}
           }}

        other ->
          {:ok,
           %Solution{
             status: :error,
             solver: metadata,
             diagnostics: %{phase: :invalid_backend_return, returned: inspect(other)}
           }}
      end
    end
  end

  def solve(_problem, _opts), do: {:error, :invalid_problem}
  @doc "Backend configurado para esta aplicación."
  def configured_backend do
    config = Application.get_env(:trading_strategy_analyzer, :portfolio_optimizer, [])

    case config do
      %{backend: backend} -> backend
      config when is_list(config) -> Keyword.get(config, :backend, @default_backend)
      _ -> @default_backend
    end
  end

  def backend(opts \\ []) do
    Keyword.get(opts, :backend) || configured_backend()
  end

  def capabilities(backend \\ configured_backend()) do
    if Code.ensure_loaded?(backend) and function_exported?(backend, :capabilities, 0) do
      backend.capabilities()
    else
      %{lp: false, qp: false, milp: false, available: false}
    end
  end

  def available_backends do
    @backends
    |> Enum.map(fn backend ->
      %{
        id: backend,
        module: backend,
        available: available?(backend),
        capabilities: capabilities(backend)
      }
    end)
  end

  def backend_metadata(backend) do
    capabilities =
      if Code.ensure_loaded?(backend) and function_exported?(backend, :capabilities, 0) do
        backend.capabilities()
      else
        %{lp: false, qp: false, milp: false}
      end

    %{
      backend: inspect(backend),
      module: inspect(backend),
      capabilities: capabilities,
      configured: backend == configured_backend()
    }
  end

  defp ensure_backend(backend) do
    cond do
      not available?(backend) -> {:error, {:backend_not_available, backend}}
      true -> :ok
    end
  end

  defp available?(backend) do
    Code.ensure_loaded?(backend) and function_exported?(backend, :solve, 2)
  end

  defp resolve_backend(requested) do
    cond do
      available?(requested) ->
        requested

      true ->
        fallback = fallback_backend()

        if fallback != requested and available?(fallback) do
          fallback
        else
          requested
        end
    end
  end

  defp fallback_backend do
    config = Application.get_env(:trading_strategy_analyzer, :portfolio_optimizer, [])

    case config do
      %{fallback_backend: backend} -> backend
      config when is_list(config) -> Keyword.get(config, :fallback_backend, @default_backend)
      _ -> @default_backend
    end
  end

  defp normalize_error(:unsupported), do: :unsupported
  defp normalize_error(:timeout), do: :timeout
  defp normalize_error(:infeasible), do: :infeasible
  defp normalize_error(:feasibility_unknown), do: :feasibility_unknown
  defp normalize_error(:unbounded), do: :unbounded
  defp normalize_error(_), do: :error
end
