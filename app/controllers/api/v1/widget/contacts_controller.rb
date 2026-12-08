class Api::V1::Widget::ContactsController < Api::V1::Widget::BaseController
  include WidgetHelper

  before_action :validate_hmac, only: [:set_user]
  before_action :validate_hmac_for_identified_update, only: [:update]

  def show; end

  def update
    identify_contact(@contact)
    verify_session_on_identified_contacts_only_inbox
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
    contact_identify_action = ContactIdentifyAction.new(
      contact: contact,
      params: identify_params,
      contact_inbox: @contact_inbox,
      discard_invalid_attrs: true
    )
    @contact = contact_identify_action.perform
  end

  # An identifier is stored only with a valid proof, so an unsigned request cannot claim
  # an identifier that its owner's verified session would later merge into.
  # A remote avatar is fetched only for a verified session or a request that proves its identifier.
  def identify_params
    identify = permitted_params.to_h.deep_symbolize_keys
    identify.delete(:identifier) unless verified_identifier?
    identify.delete(:avatar_url) unless @contact_inbox.hmac_verified? || verified_identifier?
    identify
  end

  def verify_session_on_identified_contacts_only_inbox
    return unless @web_widget.identified_contacts_only? && verified_identifier?

    @contact_inbox.update!(hmac_verified: true) unless @contact_inbox.hmac_verified?
  end

  # A contact update that proves its identifier may verify the session on an identified-contacts-only inbox.
  def action_requires_identification?
    super && !verified_identifier?
  end

  def verified_identifier?
    params[:identifier].present? && identity_proof.verified?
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

  def validate_hmac
    return unless should_verify_hmac?

    render json: { error: 'HMAC failed: Invalid Identifier Hash Provided' }, status: :unauthorized unless verified_identifier?
  end

  def should_verify_hmac?
    return true if @web_widget.identified_contacts_only?
    return false if identity_proof.none? && !@web_widget.hmac_mandatory

    # Taking an extra caution that the hmac is triggered whenever identifier is present
    return false if params[:custom_attributes].present? && params[:identifier].blank?

    true
  end

  def identity_proof
    @identity_proof ||= ContactIdentity::Verifier.new(channel: @web_widget, identifier: params[:identifier], params: params).perform
  end

  def permitted_params
    params.permit(:website_token, :identifier, :identifier_hash, :email, :name, :avatar_url, :phone_number, custom_attributes: {},
                                                                                                            additional_attributes: {})
  end
end
