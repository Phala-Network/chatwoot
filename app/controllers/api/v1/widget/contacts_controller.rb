class Api::V1::Widget::ContactsController < Api::V1::Widget::BaseController
  include WidgetHelper

  before_action :validate_hmac, only: [:set_user]
  before_action :validate_identifier_for_set_user, only: [:set_user]
  before_action :validate_hmac_for_identified_update, only: [:update]

  def show; end

  def update
    identify_contact(@contact)
  end

  def set_user
    contact = nil

    if a_different_contact?
      @contact_inbox, @widget_auth_token = build_contact_inbox_with_token(@web_widget)
      contact = @contact_inbox.contact
    else
      contact = @contact
    end

    @contact_inbox.update(hmac_verified: true) if should_verify_hmac?

    identify_contact(contact)
  end

  # TODO : clean up this with proper routes delete contacts/custom_attributes
  def destroy_custom_attributes
    @contact.custom_attributes = @contact.custom_attributes.excluding(params[:custom_attributes])
    @contact.save!
    render :update
  end

  private

  def identify_contact(contact)
    action_params = {
      contact: contact,
      params: identify_params,
      discard_invalid_attrs: true
    }
    action_params[:allow_unidentified_merge] = false if unverified_restricted_widget?

    contact_identify_action = ContactIdentifyAction.new(**action_params)
    @contact = contact_identify_action.perform
  end

  def identify_params
    identify = permitted_params.to_h.deep_symbolize_keys
    identify.delete(:avatar_url) unless @contact_inbox.hmac_verified?
    identify
  end

  def unverified_restricted_widget?
    (@web_widget.hmac_mandatory? || @web_widget.identified_contacts_only?) && !@contact_inbox.hmac_verified?
  end

  def a_different_contact?
    @contact.identifier.present? && @contact.identifier != permitted_params[:identifier]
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

    render json: { error: 'HMAC failed: Invalid Identifier Hash Provided' }, status: :unauthorized unless valid_hmac?
  end

  def should_verify_hmac?
    return true if @web_widget.hmac_mandatory? || @web_widget.identified_contacts_only?

    params[:identifier_hash].present?
  end

  def valid_hmac?
    return false if params[:identifier].blank?

    expected_hash = OpenSSL::HMAC.hexdigest(
      'sha256',
      @web_widget.hmac_token,
      params[:identifier].to_s
    )
    identifier_hash = params[:identifier_hash].to_s
    return false unless identifier_hash.bytesize == expected_hash.bytesize

    ActiveSupport::SecurityUtils.secure_compare(identifier_hash, expected_hash)
  end

  def permitted_params
    params.permit(:website_token, :identifier, :identifier_hash, :email, :name, :avatar_url, :phone_number, custom_attributes: {},
                                                                                                            additional_attributes: {})
  end
end
