defmodule Socho.LoadTest.IAT do
  @moduledoc """
  The IAT study the load test runs.

  The seed creates studies from `nodes/0`. The scenario posts the static
  results in `loadtest/iat_submission.json`.
  """

  alias Socho.Studies.Templates

  # Tree: preload, instructions, a group of versions, results
  def nodes do
    iat = Templates.get("iat")
    defaults = Map.new(iat.variables, &{&1.key, &1.default})

    iat.build.(
      Map.merge(defaults, %{
        "cat1_label" => "Flowers",
        "cat1_images" => image_urls("flower"),
        "cat2_label" => "Insects",
        "cat2_images" => image_urls("insect"),
        "att1_images" => "Joy\nLove\nPeace\nHappy\nLaughter",
        "att2_images" => "Agony\nTerrible\nHorrible\nNasty\nEvil"
      })
    )
  end

  defp image_urls(name) do
    Enum.map_join(1..5, "\n", &"https://picsum.photos/seed/#{name}#{&1}/300")
  end
end
