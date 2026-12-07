class Api::V1::Widget::ContactsController < Api::V1::Widget::BaseController
  include WidgetHelper

  before_action :validate_hmac, only: [:set_user]
  before_action :validate_identifier_for_set_user, only: [:set_user]
  before_action :validate_hmac_for_identified_update, only: [:update]

  def show; end

  def update
    @contact_inbox.with_lock do
      @contact = @contact_inbox.contact
      # Switching identities requires a new widget token from set_user.
      identify_contact unless a_different_contact?
    end
  end

  def set_user
    @contact_inbox.with_lock do
      @contact = @contact_inbox.contact
      @contact_inbox, @widget_auth_token = build_contact_inbox_with_token(@web_widget) if a_different_contact?
      @contact = @contact_inbox.contact
      identify_contact
    end
  end

  # TODO : clean up this with proper routes delete contacts/custom_attributes
  def destroy_custom_attributes
    @contact.custom_attributes = @contact.custom_attributes.excluding(params[:custom_attributes])
    @contact.save!
    render :update
  end

  private

  def identify_contact
    contact_identify_action = ContactIdentifyAction.new(
      contact: @contact,
      params: identify_params,
      discard_invalid_attrs: true,
      allow_unidentified_merge: false,
      verified_identifier: verified_identifier
    )
    @contact = contact_identify_action.perform
    @contact_inbox.update!(hmac_verified: true) if verified_identifier && !@contact_inbox.hmac_verified?
  end

  def identify_params
    identify = permitted_params.to_h.deep_symbolize_keys
    identify.delete(:identifier) unless verified_identifier
    identify.delete(:avatar_url) unless @contact_inbox.hmac_verified? || verified_identifier
    identify
  end

  def action_requires_identification?
    super && (a_different_contact? || !verified_identifier)
  end

  def a_different_contact?
    identifier = permitted_params[:identifier].presence
    identifier && @contact.identifier.present? && @contact.identifier != identifier.to_s
  end

  # The plain update endpoint is also used for anonymous prechat updates
  # (name/email/phone/custom_attributes with no identifier), which must keep
  # working on hmac_mandatory inboxes. Only the identity-binding path, where an
  # identifier is supplied and the contact can be rebound, requires HMAC.
  def validate_hmac_for_identified_update
    return if params[:identifier].blank?

    validate_hmac
  end

  def validate_identifier_for_set_user
    return if params[:identifier].present?

    render json: { error: 'Identifier is required' }, status: :unprocessable_entity
  end

  def validate_hmac
    return unless should_verify_hmac?

    render json: { error: 'HMAC failed: Invalid Identifier Hash Provided' }, status: :unauthorized unless verified_identifier
  end

  def should_verify_hmac?
    return true if @web_widget.hmac_mandatory? || @web_widget.identified_contacts_only?

    params[:identifier_hash].present?
  end

  def verified_identifier
    return @verified_identifier if defined?(@verified_identifier)

    identifier = permitted_params[:identifier].presence&.to_s
    identifier_hash = permitted_params[:identifier_hash].presence&.to_s
    @verified_identifier = valid_hmac?(identifier, identifier_hash) ? identifier : nil
  end

  def valid_hmac?(identifier, identifier_hash)
    return false if identifier.blank? || identifier_hash.blank?

    expected_hash = OpenSSL::HMAC.hexdigest(
      'sha256',
      @web_widget.hmac_token,
      identifier
    )
    return false unless identifier_hash.bytesize == expected_hash.bytesize

    ActiveSupport::SecurityUtils.secure_compare(identifier_hash, expected_hash)
  end

  def permitted_params
    params.permit(:website_token, :identifier, :identifier_hash, :email, :name, :avatar_url, :phone_number, custom_attributes: {},
                                                                                                            additional_attributes: {})
  end
end
