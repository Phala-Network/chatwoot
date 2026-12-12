class Mailbox::ConversationFinderStrategies::BaseStrategy
  include MailboxSanitizer

  # Message-level and conversation-level identifiers emitted by ConversationReplyMailer.
  MESSAGE_PATTERN = %r{conversation/([a-zA-Z0-9-]+)/messages/(\d+)@}
  FALLBACK_PATTERN = %r{account/(\d+)/conversation/([a-zA-Z0-9-]+)@}

  attr_reader :mail

  def initialize(mail)
    @mail = mail
  end

  # Returns Conversation or nil
  # Subclasses must implement this method
  def find
    raise NotImplementedError, "#{self.class} must implement #find"
  end

  private

  def extract_uuid_from_patterns(message_id)
    match = MESSAGE_PATTERN.match(message_id)
    return match[1] if match

    match = FALLBACK_PATTERN.match(message_id)
    match[2] if match
  end
end
