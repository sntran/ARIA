defmodule Board.Signature do
  @moduledoc "Signatures with Web Crypto (HMAC), for the cookie of a user and for the API."

  use Web

  @algorithm %{name: "HMAC", hash: "SHA-256"}

  @doc "Keeps the key of a secret. With no secret, the key is new."
  def start(secret) do
    secret = secret || Crypto.get_random_values(Uint8Array.new(32))
    key = SubtleCrypto.import_key("raw", secret, @algorithm, false, ["sign", "verify"])
    :persistent_term.put(__MODULE__, await(key))
  end

  @doc """
  The signature of a text. The purpose makes sure that a signature for one use is not correct
  for a different use.
  """
  def sign(purpose, text) do
    signature = await(SubtleCrypto.sign("HMAC", key(), "#{purpose}\0#{text}"))
    Base.url_encode64(to_string(signature), padding: false)
  end

  def valid?(purpose, text, signature) do
    case Base.url_decode64(signature || "", padding: false) do
      {:ok, bytes} -> await(SubtleCrypto.verify("HMAC", key(), bytes, "#{purpose}\0#{text}"))
      :error -> false
    end
  end

  defp key, do: :persistent_term.get(__MODULE__)
end
