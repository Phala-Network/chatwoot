class Mailbox::ConversationFinderStrategies::ReferencesStrategy < Mailbox::ConversationFinderStrategies::BaseStrategy
  def initialize(mail)
    super(mail)
    # Get channel once upfront to use for scoped queries
    @channel = EmailChannelFinder.new(mail).perform
  end

  def find
    return nil if mail.references.blank?
    return nil unless @channel # No valid channel found

    references = sanitize_mailbox_value(Array.wrap(mail.references))

    references.each do |reference|
      conversation = find_conversation_from_reference(reference)
      return conversation if conversation
    end

    nil
  end

  private

  def find_conversation_from_reference(reference)
    # Try extracting UUID from patterns
    uuid = extract_uuid_from_patterns(reference)
    if uuid
      # Query scoped to inbox - prevents cross-account/cross-inbox matches at database level
      conversation = Conversation.find_by(uuid: uuid, inbox_id: @channel.inbox.id)
      return conversation if conversation
    end

    # We scope to the inbox, that way we filter out messages and conversations that don't belong to the channel
    # Replies to a forwarded email start a new conversation with the forward recipient
    message = Message.find_by(source_id: reference, inbox_id: @channel.inbox.id)
    message&.conversation unless message&.forwarded?
  end
end
