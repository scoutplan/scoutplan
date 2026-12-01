require "rails_helper"

RSpec.describe WeeklyDigestMailer, type: :mailer do
  before do
    @event = FactoryBot.create(:event, :published, :requires_rsvp,
                               rsvp_closes_at: 12.hours.from_now,
                               starts_at:      36.hours.from_now,
                               ends_at:        60.hour.from_now,
                               cost_adult:     20.00,
                               cost_youth:     20.00)
    @unit = @event.unit
    @member = FactoryBot.create(:member, unit: @unit)
  end

  describe "RSVP prompt" do
    it "prompts for unresponded events" do
      mail = WeeklyDigestMailer.with(recipient: @member, unit: @unit).weekly_digest_notification
      expect(mail.body.encoded).to have_content("Your RSVP is needed")
    end

    it "doesn't prompt when events are fully responded" do
      @event.rsvps.create!(unit_membership: @member, response: "accepted", respondent: @member)
      mail = WeeklyDigestMailer.with(recipient: @member, unit: @unit).weekly_digest_notification
      expect(mail.body.encoded).not_to have_content("Your RSVP is needed")
    end
  end

  describe "payment prompt" do
    before do
      @event.rsvps.create!(unit_membership: @member, response: "accepted", respondent: @member)
    end

    it "prompts for unpaid events" do
      mail = WeeklyDigestMailer.with(recipient: @member, unit: @unit).weekly_digest_notification
      expect(mail.body.encoded).to have_content(I18n.t("events.partials.event_row.payment_outstanding"))
    end

    it "doesn't prompt for paid events" do
      @event.payments.create!(unit_membership: @member, amount: 2000, status: "paid")
      mail = WeeklyDigestMailer.with(recipient: @member, unit: @unit).weekly_digest_notification
      expect(mail.body.encoded).to have_content(I18n.t("events.partials.event_row.fully_paid"))
    end
  end

  describe "digest note" do
    it "shows the note in the HTML and text parts when one is given" do
      mail = WeeklyDigestMailer.with(recipient: @member, unit: @unit,
                                     digest_note_html: "<div>Popcorn orders due <strong>Friday</strong></div>")
                               .weekly_digest_notification
      expect(mail.html_part.body.decoded).to include("Popcorn orders due <strong>Friday</strong>")
      expect(mail.text_part.body.decoded).to include("Popcorn orders due Friday")
    end

    it "marks a draft note" do
      mail = WeeklyDigestMailer.with(recipient: @member, unit: @unit, digest_note_draft: true,
                                     digest_note_html: "<div>Unsaved wording</div>")
                               .weekly_digest_notification
      expect(mail.html_part.body.decoded).to include("DRAFT")
      expect(mail.text_part.body.decoded).to include("[DRAFT]")
    end

    it "renders as before when there's no note" do
      mail = WeeklyDigestMailer.with(recipient: @member, unit: @unit).weekly_digest_notification
      expect(mail.html_part.body.decoded).not_to include("border-left: 4px solid")
    end
  end
end
