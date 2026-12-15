# frozen_string_literal: true

require "rails_helper"

describe "adding a time slot row on the event form", type: :request do
  let(:member) { FactoryBot.create(:member, :admin) }

  before { login_as(member.user, scope: :user) }

  it "renders an editable row with times and minimums" do
    post "/event_shifts", params: { event_shift_counter: "2", show_headcount: "true",
                                    event_shift: { starts_at: "2026-12-19T11:00" } },
                          headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("event[event_shifts_attributes][2][starts_at]")
    expect(response.body).to include("2026-12-19T11:00")
    expect(response.body).to include("event[event_shifts_attributes][2][min_headcount_adult]")
  end

  it "leaves out the minimums when headcounts are off for the unit" do
    post "/event_shifts", params: { event_shift_counter: "0", show_headcount: "false" },
                          headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.body).to include("event[event_shifts_attributes][0][starts_at]")
    expect(response.body).not_to include("min_headcount_adult")
  end

  it "shows each slot's status on the event page" do
    event = FactoryBot.create(:event, unit: member.unit, status: "published", requires_rsvp: true)
    event.event_shifts.create!(starts_at: event.starts_at, ends_at: event.starts_at + 3.hours,
                               min_headcount_adult: 2, min_headcount_youth: 2)

    get unit_event_path(member.unit, event)

    expect(response.body).to include("event_time_slots")
    expect(response.body).to include("needs 2 more adults and 2 more youth")
  end
end
