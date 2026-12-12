class Mailbox::ConversationFinderStrategies::ReceiverUuidStrategy < Mailbox::ConversationFinderStrategies::BaseStrategy
  # Pattern from ApplicationMailbox::REPLY_EMAIL_UUID_PATTERN
  UUID_PATTERN = /^reply\+([0-9a-f]{8}\b-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-\b[0-9a-f]{12})$/i

  # Message-level and conversation-level identifiers emitted by ConversationReplyMailer.
  MESSAGE_PATTERN = %r{conversation/([a-zA-Z0-9-]+)/messages/(\d+)@}
  FALLBACK_PATTERN = %r{account/(\d+)/conversation/([a-zA-Z0-9-]+)@}

  def find
    uuid = extract_uuid_from_receivers
    return nil unless uuid

    Conversation.find_by(uuid: uuid)
  end

  def reply_in_thread?(conversation)
    message_ids = sanitize_mailbox_value(Array.wrap(mail.in_reply_to) + Array.wrap(mail.references)).compact_blank
    return false if message_ids.empty?
    return true if message_ids.any? { |message_id| extract_uuid_from_patterns(message_id)&.downcase == conversation.uuid }

    conversation.messages.where(private: false).exists?(source_id: message_ids)
  end

  private

  def extract_uuid_from_patterns(message_id)
    match = MESSAGE_PATTERN.match(message_id)
    return match[1] if match

    match = FALLBACK_PATTERN.match(message_id)
    match[2] if match
  end

  def extract_uuid_from_receivers
    mail_presenter = MailPresenter.new(mail)
    return nil if mail_presenter.mail_receiver.blank?

    mail_presenter.mail_receiver.each do |email|
      username = email.split('@').first
      match = username.match(UUID_PATTERN)
      return match[1] if match
    end

    nil
  end
end
