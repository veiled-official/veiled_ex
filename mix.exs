defmodule Veiled.MixProject do
  use Mix.Project

  @version "0.2.1"
  @source_url "https://github.com/veiled-official/veiled_ex"

  def project do
    [
      app: :veiled,
      version: @version,
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description:
        "Zero-dependency Elixir 1.17 / OTP 27 SDK for Veiled Bot API v10, native ETF Gateway v10 (zlib-stream), Ed25519 interactions, and Nostrum compatibility.",
      package: package(),
      source_url: @source_url,
      homepage_url: "https://veiled.lol"
    ]
  end

  def application do
    [
      extra_applications: [:logger, :inets, :ssl, :crypto]
    ]
  end

  defp deps do
    []
  end

  defp package do
    [
      name: "veiled",
      licenses: ["MIT"],
      links: %{
        "GitHub" => @source_url,
        "Veiled" => "https://veiled.lol"
      },
      files: ~w(lib examples/reference_bot.exs mix.exs README.md CHANGELOG.md LICENSE)
    ]
  end
end
