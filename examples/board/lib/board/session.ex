defmodule Board.Session do
  @moduledoc "The name of the user, in a cookie with a signature. The form of the page sends it."

  use Web

  @cookie "board"

  @doc "The name in the cookie of a request, or `nil`."
  def user(request) do
    cookies = Plug.Conn.Cookies.decode(Headers.get(request.headers, "cookie") || "")

    with [name, signature] <- String.split(cookies[@cookie] || "", "."),
         {:ok, name} <- Base.url_decode64(name, padding: false),
         true <- Board.Signature.valid?("session", name, signature),
         do: name,
         else: (_other -> nil)
  end

  @impl Web
  def fetch(request, _event) do
    # A different site must not select the name of the user.
    if Headers.get(request.headers, "sec-fetch-site") in [nil, "same-origin"] do
      name = FormData.get(await(Request.form_data(request)), "user")
      name = if is_binary(name), do: name |> String.trim() |> String.slice(0, 30), else: ""
      Response.new(nil, status: 303, headers: %{"location" => "/", "set-cookie" => cookie(name)})
    else
      Response.new("Forbidden", status: 403)
    end
  end

  defp cookie(""), do: "#{@cookie}=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0"

  defp cookie(name) do
    value =
      Base.url_encode64(name, padding: false) <> "." <> Board.Signature.sign("session", name)

    "#{@cookie}=#{value}; Path=/; HttpOnly; SameSite=Lax; Max-Age=2592000"
  end
end
