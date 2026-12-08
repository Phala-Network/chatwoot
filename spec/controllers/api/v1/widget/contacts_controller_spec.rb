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

      it 'calls contact identify without the unsigned identifier' do
        patch '/api/v1/widget/contact',
              params: params,
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expected_params = { contact: contact, params: params.except(:identifier), contact_inbox: contact_inbox, discard_invalid_attrs: true }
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

      it 'verifies the session when the update proves its identifier' do
        contact.update!(identifier: 'existing-user')
        identifier_hash = OpenSSL::HMAC.hexdigest('sha256', web_widget.hmac_token, 'existing-user')

        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, identifier: 'existing-user', identifier_hash: identifier_hash,
                        email: 'updated@test.com' },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(contact_inbox.reload.hmac_verified).to be(true)
        expect(contact.reload.email).to eq('updated@test.com')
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

      it 'succeeds when a valid identifier_hash is provided' do
        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, identifier: 'victim-identifier',
                        identifier_hash: correct_identifier_hash, name: 'Legit' },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
      end
    end

    context 'when only custom attributes are supplied without an identifier' do
      it 'does not verify the session or merge into the identified contact with the same email' do
        victim.update!(email: 'victim@test.com', custom_attributes: { plan: 'pro' })

        patch '/api/v1/widget/contact',
              params: { website_token: web_widget.website_token, email: 'victim@test.com', custom_attributes: { role: 'attacker' } },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(response.parsed_body['id']).to eq(contact.id)
        expect(contact_inbox.reload).to have_attributes(contact_id: contact.id, hmac_verified: false)
        expect(victim.reload).to have_attributes(email: 'victim@test.com', custom_attributes: { 'plan' => 'pro' })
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
    end
  end

  describe 'PATCH /api/v1/widget/contact avatar_url' do
    before { allow(Avatar::AvatarFromUrlJob).to receive(:perform_later) }

    it 'does not fetch the avatar for an unverified session' do
      patch '/api/v1/widget/contact',
            params: { website_token: web_widget.website_token, avatar_url: 'https://evil.example/avatar.png' },
            headers: { 'X-Auth-Token' => token },
            as: :json

      expect(response).to have_http_status(:success)
      expect(Avatar::AvatarFromUrlJob).not_to have_received(:perform_later)
    end

    it 'fetches the avatar for a verified session' do
      contact_inbox.update!(hmac_verified: true)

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

    context 'when custom attributes are supplied without an identifier on mandatory hmac' do
      let(:web_widget) { create(:channel_widget, account: account, hmac_mandatory: true) }
      let!(:victim) { create(:contact, account: account, identifier: 'victim-user', email: 'victim@test.com', custom_attributes: { plan: 'pro' }) }

      it 'does not verify the session or merge into the identified contact' do
        patch '/api/v1/widget/contact/set_user',
              params: { website_token: web_widget.website_token, email: 'victim@test.com', custom_attributes: { role: 'attacker' } },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(response.parsed_body['id']).to eq(contact.id)
        expect(contact_inbox.reload).to have_attributes(contact_id: contact.id, hmac_verified: false)
        expect(victim.reload).to have_attributes(email: 'victim@test.com', custom_attributes: { 'plan' => 'pro' })
      end

      it 'rejects an empty identifier even with its hash' do
        patch '/api/v1/widget/contact/set_user',
              params: { website_token: web_widget.website_token, identifier: '',
                        identifier_hash: OpenSSL::HMAC.hexdigest('sha256', web_widget.hmac_token, '') },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
        expect(contact_inbox.reload.hmac_verified).to be(false)
      end
    end

    context 'when identified contacts are required without mandatory hmac' do
      let(:web_widget) { create(:channel_widget, account: account, hmac_mandatory: false, identified_contacts_only: true) }
      let!(:victim) { create(:contact, account: account, identifier: 'victim-user', name: 'Victim') }

      it 'rejects an identifier without a hash and leaves the identified contact untouched' do
        allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)

        patch '/api/v1/widget/contact/set_user',
              params: { website_token: web_widget.website_token, identifier: 'victim-user', name: 'Attacker',
                        avatar_url: 'https://evil.example/avatar.png' },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
        expect(victim.reload.name).to eq('Victim')
        expect(Avatar::AvatarFromUrlJob).not_to have_received(:perform_later)
      end

      it 'rejects custom attributes without an identifier' do
        patch '/api/v1/widget/contact/set_user',
              params: { website_token: web_widget.website_token, email: 'test@test.com', custom_attributes: { role: 'attacker' } },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
        expect(contact_inbox.reload.hmac_verified).to be(false)
      end

      it 'verifies the session when the identifier hash is valid' do
        patch '/api/v1/widget/contact/set_user',
              params: params.merge(identifier_hash: correct_identifier_hash),
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(contact_inbox.reload.hmac_verified).to be(true)
        expect(contact.reload.identifier).to eq('test')
      end
    end

    context 'without mandatory hmac' do
      let(:web_widget) { create(:channel_widget, account: account, hmac_mandatory: false) }

      it 'does not store an unsigned identifier or fetch the avatar' do
        allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)

        patch '/api/v1/widget/contact/set_user',
              params: params.merge(name: 'Guest profile', avatar_url: 'https://evil.example/avatar.png'),
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(contact.reload).to have_attributes(identifier: nil, name: 'Guest profile')
        expect(contact_inbox.reload.hmac_verified).to be(false)
        expect(Avatar::AvatarFromUrlJob).not_to have_received(:perform_later)
      end

      it 'keeps an unsigned profile separate from a later verified session for the same identifier' do
        patch '/api/v1/widget/contact/set_user',
              params: params,
              headers: { 'X-Auth-Token' => token },
              as: :json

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
        expect(signed_contact.reload).to have_attributes(identifier: params[:identifier], email: 'verified@example.com')
        expect(contact_inbox.reload).to have_attributes(contact_id: contact.id, hmac_verified: false)
        expect(contact.reload.identifier).to be_nil
      end

      it 'stores the identifier and fetches the avatar when the identifier hash is valid' do
        allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)

        patch '/api/v1/widget/contact/set_user',
              params: params.merge(identifier_hash: correct_identifier_hash, avatar_url: 'https://assets.example/a.png'),
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(contact.reload.identifier).to eq('test')
        expect(Avatar::AvatarFromUrlJob).to have_received(:perform_later).with(contact, 'https://assets.example/a.png')
      end

      it 'verifies the session when correct identifier hash is provided' do
        patch '/api/v1/widget/contact/set_user',
              params: params.merge(identifier_hash: correct_identifier_hash),
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(contact_inbox.reload.hmac_verified).to be(true)
      end

      it 'returns error when incorrect identifier hash is provided' do
        patch '/api/v1/widget/contact/set_user',
              params: params.merge(identifier_hash: incorrect_identifier_hash),
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:unauthorized)
        expect(contact_inbox.reload.hmac_verified).to be(false)
      end

      it 'does not check the identifier hash when only custom attributes are provided' do
        patch '/api/v1/widget/contact/set_user',
              params: { website_token: web_widget.website_token, custom_attributes: { plan: 'pro' },
                        identifier_hash: incorrect_identifier_hash },
              headers: { 'X-Auth-Token' => token },
              as: :json

        expect(response).to have_http_status(:success)
        expect(contact_inbox.reload.hmac_verified).to be(false)
      end
    end
  end

  describe 'an email claimed by an anonymous session on another widget' do
    let(:anonymous_widget) { create(:channel_widget, account: account, hmac_mandatory: true) }
    let(:signed_widget) { create(:channel_widget, account: account, hmac_mandatory: true) }
    let(:attacker) { create(:contact, account: account) }
    let(:attacker_inbox) { create(:contact_inbox, contact: attacker, inbox: anonymous_widget.inbox) }
    let(:attacker_token) do
      Widget::TokenService.new(payload: { source_id: attacker_inbox.source_id, inbox_id: anonymous_widget.inbox.id }).generate_token
    end
    let(:victim) { create(:contact, account: account) }
    let(:victim_inbox) { create(:contact_inbox, contact: victim, inbox: signed_widget.inbox) }
    let(:victim_token) do
      Widget::TokenService.new(payload: { source_id: victim_inbox.source_id, inbox_id: signed_widget.inbox.id }).generate_token
    end

    it 'keeps the verified owner and the anonymous session on separate contacts' do
      patch '/api/v1/widget/contact',
            params: { website_token: anonymous_widget.website_token, email: 'victim@example.com' },
            headers: { 'X-Auth-Token' => attacker_token },
            as: :json
      expect(attacker.reload.email).to eq('victim@example.com')

      patch '/api/v1/widget/contact/set_user',
            params: { website_token: signed_widget.website_token, identifier: 'victim-id', email: 'victim@example.com',
                      identifier_hash: OpenSSL::HMAC.hexdigest('sha256', signed_widget.hmac_token, 'victim-id') },
            headers: { 'X-Auth-Token' => victim_token },
            as: :json
      expect(response).to have_http_status(:success)
      expect(victim_inbox.reload).to have_attributes(contact_id: victim.id, hmac_verified: true)
      expect(victim.reload).to have_attributes(identifier: 'victim-id', email: nil)

      patch '/api/v1/widget/contact',
            params: { website_token: anonymous_widget.website_token, name: 'Attacker', custom_attributes: { plan: 'free' } },
            headers: { 'X-Auth-Token' => attacker_token },
            as: :json
      expect(attacker_inbox.reload.contact_id).to eq(attacker.id)
      expect(attacker.reload).to have_attributes(identifier: nil, name: 'Attacker', custom_attributes: { 'plan' => 'free' })
      expect(victim.reload).to have_attributes(identifier: 'victim-id', custom_attributes: {})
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
