class Mailbox::ConversationFinder
  DEFAULT_STRATEGIES = [
    Mailbox::ConversationFinderStrategies::ReceiverUuidStrategy,
    Mailbox::ConversationFinderStrategies::InReplyToStrategy,
    Mailbox::ConversationFinderStrategies::ReferencesStrategy,
    Mailbox::ConversationFinderStrategies::NewConversationStrategy
  ].freeze

  attr_reader :matched_strategy

  def initialize(mail, strategies: DEFAULT_STRATEGIES)
    @mail = mail
    @strategies = strategies
  end

  def find
    @matched_strategy = nil

    @strategies.each do |strategy_class|
      strategy = strategy_class.new(@mail)
      conversation = strategy.find

      next unless conversation

      @matched_strategy = strategy
      strategy_name = strategy_class.name.demodulize.underscore
      Rails.logger.info "Conversation found via #{strategy_name} strategy"
      return conversation
    end

    # Should not reach here if NewConversationStrategy is in the chain
    Rails.logger.error 'No conversation found via any strategy (NewConversationStrategy missing?)'
    nil
  end
end
