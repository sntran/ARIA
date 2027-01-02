defmodule ARIA.Test.Element do
  @moduledoc """
  An element of a page in a test, as a screen reader tells it: see `ARIA.Test`.

    * `role` - the role, such as `"button"`.
    * `name` - the name, such as the text of a `<label>`.
    * `description` - the text of `aria-describedby`: a help, or an error.
    * `text` - the text in the element, with one space between two words.
    * `attributes` - the attributes of its tag, for example
      `element.attributes["aria-expanded"]`. An attribute with no value has the text `""`.
  """
  defstruct [:role, :name, :description, :text, attributes: %{}]

  @type t :: %__MODULE__{
          role: String.t(),
          name: String.t(),
          description: String.t(),
          text: String.t(),
          attributes: %{String.t() => String.t()}
        }
end
