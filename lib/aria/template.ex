defmodule ARIA.Template do
  @moduledoc """
  Templates of HTML, with the places of a page that can change.

      ~HTML\"\"\"
      <h1><%= product.name %></h1>
      <p>Stock: <%= place "stock", product.stock %></p>
      \"\"\"

  The sigil `~HTML` is a template of `EEx`. The variables of the function are the
  variables of the template. It escapes each value: a value cannot add a tag to the
  page. Put a value only in text, or in an attribute with quotes.

  `ARIA.Live` compares two versions of a page, and sends only the places that are
  different. A value that is not in a place changes the place around it.
  """

  @behaviour EEx.Engine

  @typedoc "The result of `~HTML`: its texts, and its places."
  @opaque t :: {:safe, term()}

  @doc "A template. See the module."
  defmacro sigil_HTML({:<<>>, meta, [text]}, []) do
    EEx.compile_string(text,
      engine: __MODULE__,
      file: __CALLER__.file,
      line: __CALLER__.line + if(meta[:indentation], do: 1, else: 0),
      indentation: meta[:indentation] || 0
    )
  end

  @doc ~S"""
  A place with a name, such as `<?start name="stock-3">5<?end>`. The names of the places
  of a page are different from each other.
  """
  def place(name, value), do: {:place, parts(name), parts(value)}

  @doc "A list. Each item is a place."
  def list(name, items),
    do: {:list, parts(name), Enum.map(items, fn {:place, _name, _content} = item -> item end)}

  @doc """
  A value only for the first request: the `value` of an input that the user changes, or
  a nonce that is different for each request. A different value does not change the page.
  """
  def initial(value), do: {:initial, parts(value)}

  @doc """
  The text of the element `<title>` in `c:ARIA.Live.document/2`. A different text changes
  the title of an open page.
  """
  def title(text), do: {:title, to_string(text)}

  @doc "HTML that the template does not escape. Never give it the text of a user."
  def raw(html), do: {:safe, IO.iodata_to_binary(html)}

  @doc "The HTML of a template, with the markers of its places, as iodata."
  def to_iodata({:safe, parts}), do: to_iodata(parts)
  def to_iodata({:initial, parts}), do: to_iodata(parts)
  def to_iodata({:title, text}), do: parts(text)

  def to_iodata({:place, name, content}),
    do: [~s(<?start name="#{name}">), to_iodata(content), "<?end>"]

  def to_iodata({:list, name, items}), do: to_iodata({:place, name, [items, last(name)]})
  def to_iodata(parts) when is_list(parts), do: Enum.map(parts, &to_iodata/1)
  def to_iodata(text) when is_binary(text), do: text

  @doc false
  def last(name), do: ~s(<?marker name="#{name}-last">)

  @doc false
  def parts({:safe, parts}), do: parts
  def parts({kind, _name, _content} = place) when kind in [:place, :list], do: place
  def parts({kind, _value} = part) when kind in [:initial, :title], do: part
  def parts(list) when is_list(list), do: Enum.map(list, &parts/1)
  def parts(number) when is_integer(number), do: Integer.to_string(number)

  def parts(value) do
    String.replace(to_string(value), ["&", "<", ">", "\"", "'"], fn <<char>> -> "&##{char};" end)
  end

  # The state of the engine has the code and the parts, each from the last to the first.
  @impl EEx.Engine
  def init(_options), do: {[], []}

  @impl EEx.Engine
  def handle_begin(_state), do: {[], []}

  @impl EEx.Engine
  def handle_text({code, parts}, _meta, text), do: {code, [text | parts]}

  @impl EEx.Engine
  def handle_expr({code, parts}, "=", expr) do
    part = Macro.var(:"part#{length(code)}", __MODULE__)
    {[quote(do: unquote(part) = unquote(__MODULE__).parts(unquote(expr))) | code], [part | parts]}
  end

  def handle_expr({code, parts}, "", expr), do: {[expr | code], parts}

  @impl EEx.Engine
  def handle_end(state), do: handle_body(state)

  @impl EEx.Engine
  def handle_body({code, parts}) do
    quote do
      unquote_splicing(Enum.reverse(code))
      {:safe, unquote(Enum.reverse(parts))}
    end
  end
end
