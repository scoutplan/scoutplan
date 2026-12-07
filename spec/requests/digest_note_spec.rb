# frozen_string_literal: true

require "rails_helper"

describe "weekly digest note", type: :request do
  let(:unit) { FactoryBot.create(:unit) }
  let(:admin) { FactoryBot.create(:member, :admin, unit: unit) }
  let(:plain_member) { FactoryBot.create(:member, unit: unit) }

  describe "note editor modal" do
    it "shows an admin the editor" do
      login_as(admin.user, scope: :user)

      get "/u/#{unit.to_param}/settings/digest_note/edit"

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("trix-editor")
    end

    it "saves the note and the keep setting" do
      login_as(admin.user, scope: :user)

      post "/u/#{unit.to_param}/settings/digest_note",
           params: { unit: { digest_note: "<div>Bring canned food Monday</div>" }, keep: "1" }

      unit.reload
      expect(response).to redirect_to("/u/#{unit.to_param}/settings/automated_messages")
      expect(unit.digest_note.to_plain_text).to include("Bring canned food Monday")
      expect(unit.keep_digest_note?).to be(true)
    end

    it "clears the note when saved empty" do
      unit.update!(digest_note: "<div>Old note</div>")
      login_as(admin.user, scope: :user)

      post "/u/#{unit.to_param}/settings/digest_note", params: { unit: { digest_note: "" } }

      expect(unit.reload.digest_note).to be_blank
      expect(unit.keep_digest_note?).to be(false)
    end

    it "refuses a plain member" do
      login_as(plain_member.user, scope: :user)

      post "/u/#{unit.to_param}/settings/digest_note", params: { unit: { digest_note: "<div>Hacked</div>" } }

      expect(unit.reload.digest_note.to_plain_text).not_to include("Hacked")
    end
  end

  describe "GET /u/:unit/settings/digest_preview" do
    before { unit.update!(digest_note: "<div>Bring canned food Monday</div>") }

    it "shows an admin the digest with the note" do
      login_as(admin.user, scope: :user)

      get "/u/#{unit.to_param}/settings/digest_preview"

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Bring canned food Monday")
    end

    it "previews an unsaved draft, marked DRAFT" do
      login_as(admin.user, scope: :user)

      post "/u/#{unit.to_param}/settings/digest_preview", params: { unit: { digest_note: "<div>Draft wording</div>" } }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Draft wording")
      expect(response.body).to include("DRAFT")
      expect(response.body).not_to include("Bring canned food Monday")
    end

    it "doesn't mark the saved note as a draft" do
      login_as(admin.user, scope: :user)

      get "/u/#{unit.to_param}/settings/digest_preview"

      expect(response.body).not_to include("DRAFT")
    end

    it "refuses a plain member" do
      login_as(plain_member.user, scope: :user)

      get "/u/#{unit.to_param}/settings/digest_preview"

      expect(response.body).not_to include("Bring canned food Monday")
    end
  end

  describe "POST test send" do
    it "sends the unsaved draft from the note editor and stays in the modal" do
      login_as(admin.user, scope: :user)

      expect do
        post "/u/#{unit.to_param}/members/#{admin.id}/test_communications",
             params:  { message_type: "digest", unit: { digest_note: "<div>Draft wording</div>" } },
             headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }
      end.to change { Noticed::Event.count }.by(1)

      params = Noticed::Event.last.params
      expect(params[:digest_note_html]).to include("Draft wording")
      expect(params[:digest_note_draft]).to be(true)
      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    end

    it "refuses a plain member" do
      login_as(plain_member.user, scope: :user)

      expect do
        post "/u/#{unit.to_param}/members/#{admin.id}/test_communications", params: { message_type: "digest" }
      end.not_to(change { Noticed::Event.count })
    end
  end
end
