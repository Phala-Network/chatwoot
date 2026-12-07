require 'rails_helper'

RSpec.describe '/api/v1/widget/contacts', type: :request do
  let(:account) { create(:account) }
  let(:web_widget) { create(:channel_widget, account: account) }
  let(:contact) { create(:contact, account: account, email: 'test@test.com', phone_number: '+745623239') }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: web_widget.inbox) }
  let(:payload) { { source_id: contact_inbox.source_id, inbox_id: web_widget.inbox.id } }
  let(:token) { Widget::TokenService.new(payload: payload).generate_token }

  describe 'PATCH /api/v1/widget/contact' do
    let(:params) { { website_token: web_widget.website_token, identifier: 'test' } }

    context 'with invalid website token' do
      it 'returns unauthorized' do
        patch '/api/v1/widget/contact', params: { website_token: '' }
        expect(response).to have_http_status(:not_found)
      end
    end

    context 'with correct website token' do
      let(:identify_action) { double }

      before do
        allow(ContactIdentifyAction).to receive(:new).and_return(identify_action)
        allow(identify_action).to receive(:perform).and_return(contact)
      end

      it 'omits an unsigned identifier from the contact update' do
        patch '/api/v1/widget/contact',
              params: params,
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expected_params = {
          contact: contact, params: params.except(:identifier), discard_invalid_attrs: true, allow_unidentified_merge: false, verified_identifier: nil
        }
        expect(ContactIdentifyAction).to have_received(:new).with(expected_params)
        expect(identify_action).to have_received(:perform)
      end
    end

    context 'with update contact' do
      let(:params) { { website_token: web_widget.website_token } }

      it 'dont update phone number if invalid phone number passed' do
        patch '/api/v1/widget/contact',
              params: params.merge({ phone_number: '45623239' }),
              headers: { 'X-Auth-Token' => token },
              as: :json
        body = response.parsed_body
        expect(body['has_phone_number']).to be true
        contact.reload
        expect(contact.phone_number).to eq('+745623239')
        expect(response).to have_http_status(:success)
      end

      it 'update phone number if valid phone number passed' do
        patch '/api/v1/widget/contact',
              params: params.merge({ phone_number: '+245623239' }),
              headers: { 'X-Auth-Token' => token },
              as: :json
        body = response.parsed_body
        expect(body['has_phone_number']).to be true
        contact.reload
        expect(contact.phone_number).to eq('+245623239')
        expect(response).to have_http_status(:success)
      end

      it 'dont update email if invalid email passed' do
        patch '/api/v1/widget/contact',
              params: params.merge({ email: 'test@' }),
              headers: { 'X-Auth-Token' => token },
              as: :json
        body = response.parsed_body
        expect(body['has_email']).to be true
        contact.reload
        expect(contact.email).to eq('test@test.com')
        expect(response).to have_http_status(:success)
      end

      it 'dont update email if empty value email passed' do
        patch '/api/v1/widget/contact',
              params: params.merge({ email: '' }),
              headers: { 'X-Auth-Token' => token },
              as: :json
        body = response.parsed_body
        expect(body['has_email']).to be true
        contact.reload
        expect(contact.email).to eq('test@test.com')
        expect(response).to have_http_status(:success)
      end

      it 'dont update email if nil value email passed' do
        patch '/api/v1/widget/contact',
              params: params.merge({ email: nil }),
              headers: { 'X-Auth-Token' => token },
              as: :json
        body = response.parsed_body
        expect(body['has_email']).to be true
        contact.reload
        expect(contact.email).to eq('test@test.com')
        expect(response).to have_http_status(:success)
      end

      it 'update email if valid email passed' do
        patch '/api/v1/widget/contact',
              params: params.merge({ email: 'test-1@test.com' }),
              headers: { 'X-Auth-Token' => token },
              as: :json
        body = response.parsed_body
        expect(body['has_email']).to be true
        contact.reload
        expect(contact.email).to eq('test-1@test.com')
        expect(response).to have_http_status(:success)
      end
    end

    context 'when identified contacts are required' do
      let(:web_widget) { create(:channel_widget, account: account, identified_contacts_only: true, hmac_mandatory: false) }
      let!(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: web_widget.inbox) }

      it 'rejects an unverified anonymous update without changing the contact' do
        expect do
          patch '/api/v1/widget/contact',
                params: { website_token: web_widget.website_token, email: 'blocked@test.com', name: 'Blocked' },
                headers: { 'X-Auth-Token' => token },
                as: :json
        end.not_to change(Contact, :count)

        expect(response).to have_http_status(:forbidden)
        expect(response.parsed_body['error']).to eq('Contact must be identified')
        expect(contact.reload.email).to eq('test@test.com')
      end

      it 'rejects an unverified identified update without an identifier hash' do
        contact.update!(identifier: 'existing-user', name: 'Original')

        expect do
          patch '/api/v1/widget/contact',
                params: { website_token: web_widget.website_token, identifier: 'existing-user', name: 'Attacker' },
                headers: { 'X-Auth-Token' => token },
                as: :json
        end.not_to change(Contact, :count)

        expect(response).to have_http_status(:forbidden)
        expect(contact.reload.name).to eq('Original')
      end

      it 'rejects an unverified identified update with an invalid identifier hash' do
        contact.update!(identifier: 'existing-user', name: 'Original')

        expect do
          patch '/api/v1/widget/contact',
                params: { website_token: web_widget.website_token, identifier: 'existing-user',
                          identifier_hash: 'invalid', name: 'Attacker' },
                headers: { 'X-Auth-Token' => token },
                as: :json
        end.not_to change(Contact, :count)

        expect(response).to have_http_status(:forbidden)
        expect(contact.reload.name).to eq('Original')
      end

      it 'allows an identified anonymous update' do
        contact_inbox.update!(hmac_verified: true)

        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, email: 'updated@test.com' },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(contact.reload.email).to eq('updated@test.com')
      end

      it 'binds the verified identifier and discards conflicting email and phone' do
        identified_contact = create(:contact, account: account, identifier: 'returning-visitor')
        other_contact = create(:contact, account: account, email: 'other@example.com', phone_number: '+15555550100')
        identifier_hash = OpenSSL::HMAC.hexdigest('sha256', web_widget.hmac_token, identified_contact.identifier)

        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, identifier: identified_contact.identifier, identifier_hash: identifier_hash,
                        email: other_contact.email, phone_number: other_contact.phone_number },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(response.parsed_body['id']).to eq(identified_contact.id)
        expect(contact_inbox.reload).to have_attributes(hmac_verified: true, contact_id: identified_contact.id)
        expect(identified_contact.reload).to have_attributes(identifier: 'returning-visitor', email: 'test@test.com', phone_number: '+745623239')
        expect(other_contact.reload).to have_attributes(identifier: nil, email: 'other@example.com', phone_number: '+15555550100')
      end
    end
  end

  describe 'PATCH /api/v1/widget/contact with HMAC enforcement' do
    let(:web_widget) { create(:channel_widget, account: account, hmac_mandatory: true) }
    let!(:victim) { create(:contact, account: account, identifier: 'victim-identifier', name: 'Victim') }
    let(:correct_identifier_hash) { OpenSSL::HMAC.hexdigest('sha256', web_widget.hmac_token, 'victim-identifier') }

    context 'when an identifier is supplied on a mandatory-hmac inbox' do
      it 'rejects when identifier_hash is omitted' do
        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, identifier: 'victim-identifier', name: 'Attacker' },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
        expect(victim.reload.name).to eq('Victim')
      end

      it 'rejects when identifier_hash is blank' do
        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, identifier: 'victim-identifier', identifier_hash: '', name: 'Attacker' },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
        expect(victim.reload.name).to eq('Victim')
      end

      it 'rejects when identifier_hash is null' do
        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, identifier: 'victim-identifier', identifier_hash: nil, name: 'Attacker' },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
        expect(victim.reload.name).to eq('Victim')
      end

      it 'rejects when identifier_hash is invalid' do
        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, identifier: 'victim-identifier',
                        identifier_hash: 'DEFINITELY_INVALID_AAAAA_NOT_A_REAL_HMAC', name: 'Attacker' },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
        expect(victim.reload.name).to eq('Victim')
      end

      it 'verifies the session and merges it into the contact that owns the proven identifier' do
        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, identifier: 'victim-identifier',
                        identifier_hash: correct_identifier_hash, name: 'Legit' },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(response.parsed_body['id']).to eq(victim.id)
        expect(contact_inbox.reload).to have_attributes(hmac_verified: true, contact_id: victim.id)
        expect(victim.reload.name).to eq('Legit')
        expect(Contact.exists?(contact.id)).to be(false)
      end

      it 'keeps the existing identity on an update for a different signed identifier' do
        contact.update!(identifier: 'current-visitor')
        contact_inbox.update!(hmac_verified: true)

        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, identifier: victim.identifier, identifier_hash: correct_identifier_hash },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(response.parsed_body['id']).to eq(contact.id)
        expect(contact_inbox.reload.contact_id).to eq(contact.id)
        expect(contact.reload.identifier).to eq('current-visitor')
      end
    end

    context 'when no identifier is supplied (anonymous prechat update)' do
      it 'allows updating name/email without an identifier_hash' do
        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, email: 'prechat@test.com', name: 'Prechat User' },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(victim.reload.email).to be_nil
        expect(Contact.from_email('prechat@test.com')).to be_present
        expect(response).to have_http_status(:success)
      end

      it 'does not merge into an existing unidentified contact by email' do
        existing_contact = create(:contact, account: account, email: 'victim@test.com', name: 'Existing Victim',
                                            custom_attributes: { role: 'owner' })

        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, email: 'victim@test.com',
                        custom_attributes: { role: 'attacker' } },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(response.parsed_body['id']).to eq(contact.id)
        expect(existing_contact.reload.custom_attributes).to eq('role' => 'owner')
      end

      it 'does not enqueue avatar download for an unverified contact' do
        allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)

        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, avatar_url: 'https://evil.example/avatar.png' },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(Avatar::AvatarFromUrlJob).not_to have_received(:perform_later)
      end
    end
  end

  describe 'PATCH /api/v1/widget/contact avatar_url authorization' do
    it 'does not enqueue avatar download when contact_inbox is not hmac_verified' do
      allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)

      patch '/api/v1/widget/contact',
            params: { website_token: web_widget.website_token, avatar_url: 'https://evil.example/avatar.png' },
            headers: { 'X-Auth-Token' => token },
            as: :json

      expect(response).to have_http_status(:success)
      expect(Avatar::AvatarFromUrlJob).not_to have_received(:perform_later)
    end

    it 'enqueues avatar download when contact_inbox is hmac_verified' do
      contact_inbox.update!(hmac_verified: true)
      allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)

      patch '/api/v1/widget/contact',
            params: { website_token: web_widget.website_token, avatar_url: 'https://assets.example/avatar.png' },
            headers: { 'X-Auth-Token' => token },
            as: :json

      expect(response).to have_http_status(:success)
      expect(Avatar::AvatarFromUrlJob).to have_received(:perform_later).with(contact, 'https://assets.example/avatar.png')
    end
  end

  describe 'PATCH /api/v1/widget/contact/set_user' do
    let(:params) { { website_token: web_widget.website_token, identifier: 'test' } }
    let(:web_widget) { create(:channel_widget, account: account, hmac_mandatory: true, identified_contacts_only: true) }
    let(:correct_identifier_hash) { OpenSSL::HMAC.hexdigest('sha256', web_widget.hmac_token, params[:identifier].to_s) }
    let(:incorrect_identifier_hash) { 'test' }

    context 'when the current contact identifier is different from param identifier' do
      before do
        contact.update(identifier: 'random')
      end

      it 'return a new contact for the provided identifier' do
        patch '/api/v1/widget/contact/set_user',
              params: params.merge(identifier_hash: correct_identifier_hash),
              headers: { 'X-Auth-Token' => token },
              as: :json

        body = response.parsed_body
        expect(body['id']).not_to eq(contact.id)
        expect(body['widget_auth_token']).not_to be_nil
        expect(Contact.find(body['id']).contact_inboxes.first.hmac_verified?).to be(true)
      end
    end

    context 'with mandatory hmac' do
      let(:identify_action) { double }

      before do
        allow(ContactIdentifyAction).to receive(:new).and_return(identify_action)
        allow(identify_action).to receive(:perform).and_return(contact)
      end

      it 'returns success when correct identifier hash is provided' do
        patch '/api/v1/widget/contact/set_user',
              params: params.merge(identifier_hash: correct_identifier_hash),
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
      end

      it 'returns error when incorrect identifier hash is provided' do
        patch '/api/v1/widget/contact/set_user',
              params: params.merge(identifier_hash: incorrect_identifier_hash),
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
      end

      it 'returns error when identifier hash is blank' do
        patch '/api/v1/widget/contact/set_user',
              params: params.merge(identifier_hash: ''),
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
      end

      it 'returns error when identifier hash is not provided' do
        patch '/api/v1/widget/contact/set_user',
              params: params,
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when custom_attributes is supplied without an identifier on mandatory hmac' do
      let!(:email_victim) do
        create(:contact, account: account, email: 'victim@test.com', name: 'Victim', custom_attributes: { plan: 'pro' })
      end

      it 'rejects without identifier_hash and does not merge by email or fetch avatar' do
        allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)

        patch '/api/v1/widget/contact/set_user',
              params: {
                website_token: web_widget.website_token,
                email: 'victim@test.com',
                avatar_url: 'https://evil.example/ssrf.png',
                custom_attributes: { role: 'attacker' }
              },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
        expect(email_victim.reload.custom_attributes).to eq('plan' => 'pro')
        expect(Avatar::AvatarFromUrlJob).not_to have_received(:perform_later)
      end

      it 'rejects with invalid identifier_hash' do
        patch '/api/v1/widget/contact/set_user',
              params: {
                website_token: web_widget.website_token,
                identifier_hash: incorrect_identifier_hash,
                custom_attributes: { role: 'attacker' }
              },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
      end

      it 'rejects an empty identifier even with its HMAC hash' do
        empty_hmac = OpenSSL::HMAC.hexdigest('sha256', web_widget.hmac_token, '')

        patch '/api/v1/widget/contact/set_user',
              params: {
                website_token: web_widget.website_token,
                identifier: '',
                identifier_hash: empty_hmac,
                custom_attributes: { role: 'attacker' }
              },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when identified_contacts_only is enabled without hmac_mandatory' do
      let(:web_widget) { create(:channel_widget, account: account, hmac_mandatory: false, identified_contacts_only: true) }
      let!(:identified_victim) { create(:contact, account: account, identifier: 'victim-user', name: 'Victim') }

      it 'rejects set_user without an identifier_hash and leaves victim untouched' do
        allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)

        patch '/api/v1/widget/contact/set_user',
              params: {
                website_token: web_widget.website_token,
                identifier: 'victim-user',
                name: 'Attacker',
                avatar_url: 'https://evil.example/ssrf.png'
              },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
        expect(identified_victim.reload.name).to eq('Victim')
        expect(Avatar::AvatarFromUrlJob).not_to have_received(:perform_later)
      end

      it 'rejects set_user with custom_attributes and no identifier' do
        patch '/api/v1/widget/contact/set_user',
              params: {
                website_token: web_widget.website_token,
                email: 'test@test.com',
                custom_attributes: { role: 'attacker' }
              },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
      end

      it 'succeeds and marks contact_inbox hmac_verified when valid identifier_hash is provided' do
        allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)

        patch '/api/v1/widget/contact/set_user',
              params: params.merge(identifier_hash: correct_identifier_hash, avatar_url: 'https://assets.example/a.png'),
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(contact_inbox.reload.hmac_verified?).to be(true)
        expect(Avatar::AvatarFromUrlJob).to have_received(:perform_later).with(contact, 'https://assets.example/a.png')
      end
    end

    context 'when hmac is optional and identified_contacts_only is disabled' do
      let(:web_widget) { create(:channel_widget, account: account, hmac_mandatory: false, identified_contacts_only: false) }

      it 'keeps an unsigned profile separate from a later verified session for the same submitted identifier' do
        patch '/api/v1/widget/contact/set_user',
              params: params.merge(name: 'Guest profile'),
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(contact.reload).to have_attributes(identifier: nil, name: 'Guest profile')

        signed_widget = create(:channel_widget, account: account, hmac_mandatory: true)
        signed_contact = create(:contact, account: account, email: 'verified@example.com')
        signed_inbox = create(:contact_inbox, contact: signed_contact, inbox: signed_widget.inbox)
        signed_token = Widget::TokenService.new(payload: { source_id: signed_inbox.source_id, inbox_id: signed_widget.inbox.id }).generate_token
        identifier_hash = OpenSSL::HMAC.hexdigest('sha256', signed_widget.hmac_token, params[:identifier])

        patch '/api/v1/widget/contact/set_user',
              params: { website_token: signed_widget.website_token, identifier: params[:identifier], identifier_hash: identifier_hash },
              headers: { 'X-Auth-Token' => signed_token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(signed_inbox.reload).to have_attributes(contact_id: signed_contact.id, hmac_verified: true)

        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, email: 'guest@example.com' },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(contact_inbox.reload).to have_attributes(contact_id: contact.id, hmac_verified: false)
        expect(contact.reload.email).to eq('guest@example.com')
        expect(signed_contact.reload).to have_attributes(identifier: params[:identifier], email: 'verified@example.com')
      end

      it 'rejects set_user without an identifier' do
        allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)

        patch '/api/v1/widget/contact/set_user',
              params: {
                website_token: web_widget.website_token,
                email: 'victim@test.com',
                avatar_url: 'https://evil.example/ssrf.png',
                custom_attributes: { role: 'attacker' }
              },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unprocessable_entity)
        expect(Avatar::AvatarFromUrlJob).not_to have_received(:perform_later)
      end

      it 'rejects set_user when custom_attributes and invalid identifier_hash are provided' do
        patch '/api/v1/widget/contact/set_user',
              params: {
                website_token: web_widget.website_token,
                identifier_hash: incorrect_identifier_hash,
                custom_attributes: { role: 'attacker' }
              },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
      end

      it 'does not enqueue avatar download when identifier_hash is omitted' do
        allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)

        patch '/api/v1/widget/contact/set_user',
              params: params.merge(avatar_url: 'https://evil.example/ssrf.png'),
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(contact_inbox.reload.hmac_verified?).to be(false)
        expect(Avatar::AvatarFromUrlJob).not_to have_received(:perform_later)
      end

      it 'enqueues avatar download when valid identifier_hash is provided' do
        allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)

        patch '/api/v1/widget/contact/set_user',
              params: params.merge(identifier_hash: correct_identifier_hash, avatar_url: 'https://assets.example/a.png'),
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(contact_inbox.reload.hmac_verified?).to be(true)
        expect(Avatar::AvatarFromUrlJob).to have_received(:perform_later).with(contact, 'https://assets.example/a.png')
      end
    end
  end

  describe 'POST /api/v1/widget/destroy_custom_attributes' do
    let(:params) { { website_token: web_widget.website_token, identifier: 'test', custom_attributes: ['test'] } }

    context 'with invalid website token' do
      it 'returns unauthorized' do
        post '/api/v1/widget/destroy_custom_attributes', params: { website_token: '' }
        expect(response).to have_http_status(:not_found)
      end
    end

    context 'with correct website token' do
      it 'calls destroy custom attributes' do
        post '/api/v1/widget/destroy_custom_attributes',
             params: params,
             headers: { 'X-Auth-Token' => token },
             as: :json
        expect(contact.reload.custom_attributes).to eq({})
      end

      it 'returns presence flags instead of the stored contact details' do
        contact.update!(email: 'stored@example.com', phone_number: '+15555550100', custom_attributes: { test: 'test', plan: 'pro' })

        post '/api/v1/widget/contact/destroy_custom_attributes',
             params: params,
             headers: { 'X-Auth-Token' => token },
             as: :json

        expect(response).to have_http_status(:success)
        expect(contact.reload.custom_attributes).to eq({ 'plan' => 'pro' })
        expect(response.parsed_body).to include('has_email' => true, 'has_name' => true, 'has_phone_number' => true)
        expect(response.parsed_body.keys).not_to include('email', 'name', 'phone_number', 'custom_attributes', 'additional_attributes')
      end
    end
  end
end
