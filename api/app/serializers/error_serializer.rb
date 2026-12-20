class ErrorSerializer
  # code: a stable machine word for clients that must tell this error from
  # others with the same status (e.g. "insufficient_scope").
  def self.serialize(messages, status:, code: nil)
    messages = Array(messages)
    {
      errors: messages.map { |msg| { message: msg } },
      status: status,
      code: code
    }.compact
  end
end
