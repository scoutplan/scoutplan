# frozen_string_literal: true

require "humanize"

# controller for Events
# rubocop:disable Metrics/ClassLength
# rubocop:disable Metrics/AbcSize
# rubocop:disable Metrics/MethodLength
# rubocop:disable Metrics/CyclomaticComplexity
class EventsController < UnitContextController
  layout :current_layout

  # How far back the agenda list loads so the "Show past events" toggle has something to reveal.
  # this_season_starts_at rolls back to the most recent August, so for most of the year the season
  # start is safely in the past -- but through August it *is* the current month, which left the
  # toggle inert. Falling back to a fixed window makes the control behave the same year-round.
  PAST_EVENT_LOOKBACK = 3.months

  before_action :authenticate_user!, if: :needs_authentication?
  before_action :find_event,
                except: %i[index slow_list list calendar threeup paged_list spreadsheet create new bulk_publish public my_rsvps signups
                           repeat_options]
  before_action :collate_rsvps, only: [:show, :rsvps]
  before_action :set_calendar_dates, only: [:calendar, :slow_list, :paged_list]
  before_action :remember_unit_events_path, only: [:slow_list, :list, :calendar]

  def needs_authentication?
    return false if params[:action] == "public"
    return false if current_unit.public_calendar?

    true
  end

  def index
    variant = cookies[:event_index_variation] || "list"

    case variant
    when "calendar"
      redirect_to calendar_redirect_unit_events_path(current_unit)
    when "threeup"
      redirect_to threeup_unit_events_path(current_unit)
    when "slow_list"
      redirect_to slow_list_unit_events_path(current_unit)
    else
      redirect_to list_unit_events_path(current_unit)
    end
  end

  # rubocop:disable Layout/LineLength
  def calendar
    month = params[:month] || cookies[:calendar_month] || Date.current.month
    year = params[:year] || cookies[:calendar_year] || Date.current.year

    redirect_to calendar_unit_events_path(current_unit, year: year, month: month) and return unless params[:year] && params[:month]

    cookies[:event_index_variation] = "calendar"
    cookies[:calendar_year] = year
    cookies[:calendar_month] = month
    @events = scope_for_calendar.all
  end
  # rubocop:enable Layout/LineLength

  def spreadsheet
    find_spreadsheet_events
  end

  def history
    @versions = @event.versions
  end

  def slow_list
    respond_to do |format|
      format.html do
        @current_month = params[:current_month]&.split("-")&.map(&:to_i)
        cookies[:event_index_variation] = "slow_list"
        find_slow_list_events
      end
      format.pdf { send_fridge_calendar }
      format.turbo_stream { prepare_turbo_stream }
    end
  end

  def list
    respond_to do |format|
      format.html do
        cookies[:event_index_variation] = "list"
        if params[:chunk].present?
          find_events_for_chunk
          render "list_chunk", layout: false
        else
          find_list_events
        end
      end
      format.turbo_stream { prepare_list_turbo_stream }
    end
  end

  # TODO: clean this up
  def threeup
    @query_year = params[:year]&.to_i || Date.current.year
    @query_month = params[:month]&.to_i || Date.current.month
    @start_date = Date.new(@query_year, @query_month, 1)
    @end_date = (@start_date + 3.months).end_of_month
    @back_date = Date.new(@query_year, @query_month, 1) - 3.months
    @forward_date = Date.new(@query_year, @query_month, 1) + 3.months

    respond_to do |format|
      format.html do
        cookies[:event_index_variation] = "threeup"
        find_threeup_events
      end
    end
  end

  def paged_list
    respond_to do |format|
      format.html { set_page_and_extract_portion_from scope_for_paged_list }
      format.pdf { send_fridge_calendar }
      format.turbo_stream { prepare_turbo_stream }
    end
  end

  def public
    @events = current_unit.events.published.future.limit(params[:limit] || 4)

    # TODO: limit this to the unit's designated site(s)
    response.headers["X-Frame-Options"] = "ALLOW"
    render "public_index", layout: "public"
  end

  def repeat_options
    @starts_at = params[:starts_at]&.to_date || Date.current
    @starts_at = @starts_at.advance(weeks: 1)
    @ends_at = current_unit.season_ends_at(@starts_at)
  end

  # rubocop:disable Metrics/PerceivedComplexity
  def show
    authorize @event
    if Flipper.enabled?(:timezone_diagnostics, current_unit)
      @event.report_timezone_snapshot(context: "show:#{request.format.symbol}")
    end
    @can_edit = policy(@event).edit?
    @can_organize = policy(@event).rsvps?
    @current_family = current_member&.family
    if @event.requires_payment? && Flipper.enabled?(:payments, current_unit) && @current_family.present?
      @payments = @event.payments.paid.where(unit_membership_id: @current_family.map(&:id))
      @family_rsvps = @event.rsvps.where(unit_membership_id: @current_family.map(&:id))
      @subtotal = (@family_rsvps.accepted.youth.count * @event.cost_youth) + (@family_rsvps.accepted.adult.count * @event.cost_adult)
      @transaction_fee = current_unit.payments_enabled? ? StripePaymentService.new(current_unit).member_transaction_fee(@subtotal) : 0
      @total_cost = @subtotal + @transaction_fee
      @total_paid = (@payments&.sum(:amount) || 0) / 100
      @amount_due = @total_cost - @total_paid
    end
    page_title current_unit.name, @event.title
    respond_to do |format|
      format.html
      format.pdf { send_event_brief }
      format.ics { send_ical }
    end
  end
  # rubocop:enable Metrics/PerceivedComplexity

  def edit
    authorize @event
  end

  # GET /units/:unit_id/events/:id/rsvp
  # this is a variation on the 'show' action that swaps
  # out the RSVP panel on the modal with a form where users
  # can add/user their RSVPs.
  # TODO: is there a better, more RESTful way of doing this?
  def edit_rsvps
    authorize @event
  end

  # POST /:unit_id/events/new
  def new
    if params[:parent_event_id]
      @parent_event = current_unit.events.find(params[:parent_event_id])
      unless EventPolicy.new(current_member, @parent_event).edit?
        redirect_to unit_events_path(current_unit), status: :user_not_authorized
      end
    end

    if (source_event_id = params[:source_event_id])
      @event = EventDuplicationService.new(current_unit, source_event_id).build
    else
      build_prototype_event
    end
    authorize @event
    @presenter = EventPresenter.new(@event, current_member)
  end

  # POST /:unit_id/events
  def create
    @event = current_unit.events.new(event_params)
    authorize @event

    if @event.save!
      @event.report_timezone_snapshot(context: "create")
      if params[:event][:attachments].present?
        params[:event][:attachments].each do |attachment|
          @event.attachments.attach(attachment)
        end
      end

      redirect_to [current_unit, @event], notice: t("helpers.label.event.create_confirmation", event_name: @event.title)
    else
      redirect_to "new", alert: "Event could not be created."
    end
  end

  # PATCH /:unit_id/events/:event_id
  def update
    authorize @event
    @event.current_member = current_member
    @event.update!(event_params)
    @event.cover_photo.purge if params[:remove_cover_photo] == "1"
    @event.report_timezone_snapshot(context: "update")

    respond_to do |format|
      format.html { redirect_after_update }
      format.turbo_stream
    end
  end

  # where the user should land after leaving or saving @event: back on the event
  # itself, unless it isn't persisted yet or they came from the calendar view
  def post_event_path
    return unit_events_path(current_unit) if @event.nil? || @event.new_record?
    return unit_events_path(current_unit) if cookies[:event_index_variation] == "calendar"

    unit_event_path(@event.unit, @event)
  end
  helper_method :post_event_path

  def redirect_after_update
    redirect_to post_event_path
  end

  def destroy
    authorize @event

    # prevent deleting from spreadsheet if there are accepted RSVPs
    return if params[:context] == "spreadsheet" && @event.rsvps.accepted_intent.any?

    @event.destroy!
    respond_to do |format|
      format.html do
        redirect_to unit_events_path(current_unit), notice: "Event has been permanently removed from the schedule."
      end
      format.turbo_stream
    end
  end

  def destroy_series
    authorize @event
    events = current_unit.events.where(series_parent_id: @event.id).or(Event.where(id: @event.id))
    events.destroy_all
    redirect_to unit_events_path(current_unit),
                notice: "The #{@event.title} series has been permanently removed from the schedule."
  end

  # member-facing view showing all RSVPable events and their responses
  def my_rsvps
    @events = current_unit.events.rsvp_required.published.future
  end

  def signups
    @events = current_unit.events.rsvp_required.published.future
    respond_to do |format|
      format.pdf do
        render_printable_signups
      end
    end
  end

  def render_printable_signups
    events = @events.select(&:rsvp_open?)

    render(pdf:         "#{current_unit.name} Signups as of #{Date.current.strftime('%-d %B %Y')}",
           layout:      "pdf",
           encoding:    "utf8",
           orientation: "landscape",
           locals:      { events: events },
           margin:      { top: 20, bottom: 20 },
           header:      { html: { template: "events/partials/index/signup_header" } })
  end

  def publish
    authorize @event
    return if @event.published? # don't publish it twice

    @event.update!(status: :published)

    # TODO: EventNotifier.after_publish(@event)
    flash[:notice] = t("events.publish_message", title: @event.title)
    redirect_to @event
  end

  # POST /units/:id/events/bulk_publish
  def bulk_publish
    events = current_unit.events.where(id: params[:event_ids])

    events.each do |event|
      authorize event, :publish?
      event.update!(status: :published)
    end

    # TODO: EventNotifier.after_bulk_publish(current_unit, events)
    flash[:notice] = t("events.index.bulk_publish.success_message")

    redirect_to unit_events_path(current_unit)
  end

  # GET cancel
  # display cancel dialog where user confirms cancellation and where
  # notification options are chosen
  def cancel
    redirect_to [current_unit, @event], alert: "Event is already cancelled." and return if @event.cancelled?
  end

  # POST cancel
  # actually cancel the event and send out notifications
  def perform_cancellation
    service = EventCancellationService.new(@event, event_params)

    service.cancel(params[:delete])

    redirect_to unit_events_path(current_unit), notice: "Event has been cancelled."
  end

  def organizer_package
    respond_to do |format|
      format.pdf do
        pdf = Pdf::EventOrganizerPackage.new(@event)
        send_data pdf.render, filename: pdf.filename, type: "application/pdf", disposition: "inline"
      end
    end
  end

  # this override is needed to pass the membership instead of the user
  # as the object to be evaluated in Pundit policies
  def pundit_user
    current_member
  end

  private

  # the default Event will start on the first Saturday at least 4 weeks (28 days) from today
  # from 10 AM to 4 PM with RSVPs closing a week before start
  def build_prototype_event
    @event = Event.new(
      unit:           current_unit,
      starts_at:      28.days.from_now.next_occurring(:saturday).change({ hour: 10 }),
      ends_at:        28.days.from_now.next_occurring(:saturday).change({ hour: 16 }),
      rsvp_closes_at: 21.days.from_now.next_occurring(:saturday).change({ hour: 10 }),
      rsvp_opens_at:  Date.current,
      event_category: current_unit.event_categories.first
    )
    if (date_s = params[:date]).present?
      @event.starts_at = date_s.to_date
      @event.ends_at = date_s.to_date
    end
    # %w[departure arrival activity].each do |location_type|
    #   @event.event_locations.find_or_initialize_by(location_type: location_type)
    # end
    set_default_times
    @member_rsvps = current_member.event_rsvps
  end

  def collate_rsvps
    @non_respondents = @event.unit.members.status_active - @event.rsvps.collect(&:member)
  end

  # def destroy_series
  #   return unless @event.series_parent.present?

  #   current_unit.events.where(series_parent_id: @event.series_parent_id).destroy_all
  # end

  # set sensible default start and end times based on the day of the week
  def set_default_times
    case @event.starts_at.wday
    when 0, 6 # saturday or sunday
      @event.starts_at = @event.starts_at.change({ hour: 10 })
      @event.ends_at = @event.ends_at.change({ hour: 16 })
    when 5 # friday
      @event.starts_at = @event.starts_at.change({ hour: 17 })
      @event.ends_at = @event.starts_at + 2.days
      @event.ends_at = @event.ends_at.change({ hour: 10 })
    else # mon-thurs
      @event.starts_at = @event.starts_at.change({ hour: 19 })
      @event.ends_at = @event.ends_at.change({ hour: 20, min: 30 })
    end
  end

  def find_event
    @event = current_unit.events.includes(:event_rsvps, event_organizers: { unit_membership: :user },
                                                        unit:             { unit_memberships: :user }).find(event_id)
    @presenter = EventPresenter.new(@event, current_member)
  end

  def event_id
    params[:event_id] || params[:id]
  end

  # permitted parameters
  def event_params
    p = params.require(:event).permit(:title, :event_category_id, :location, :address, :description,
                                      :short_description, :requires_rsvp, :includes_activity, :activity_name,
                                      :all_day, :starts_at_date, :starts_at_time, :ends_at_date, :ends_at_time, :repeats,
                                      :repeats_until, :departs_from, :status, :venue_phone, :message_audience,
                                      :max_total_attendees, :min_headcount_adult, :min_headcount_youth,
                                      :rsvp_closes_at, :rsvp_opens_at, :shift_name,
                                      :note, :cost_youth, :cost_adult, :online, :website, :online_url,
                                      :notify_members, :notify_recipients, :notify_message, :document_library_ids,
                                      :cover_photo, packing_list_ids: [], attachments: [], private_attachments: [], tag_list: [],
                                      event_organizer_unit_membership_ids: [],
                                      event_locations_attributes: [:id, :location_type, :location_id, :event_id, :url, :_destroy],
                                      event_organizers_attributes: [:unit_membership_id],
                                      event_shifts_attributes: [:id, :name, :starts_at, :ends_at,
                                                                :min_headcount_adult, :min_headcount_youth, :_destroy])

    p[:tag_list] ||= []
    p[:packing_list_ids] = p[:packing_list_ids].reject(&:blank?) if p[:packing_list_ids].present?
    p[:starts_at] = Date.parse(p[:starts_at_date]).in_time_zone(current_unit.time_zone) if p[:all_day] == "true"
    p[:ends_at] = Date.parse(p[:ends_at_date]).in_time_zone(current_unit.time_zone) if p[:all_day] == "true"

    # process_event_locations_attributes(p)
    process_packlist_ids(p)
  end

  # iterates through event_location_attributes and adds _destroy: true where appropriate
  def process_event_locations_attributes(p)
    return p unless (elas = p[:event_locations_attributes])

    elas.each do |key, value_hash|
      if value_hash[:id] != "" && value_hash[:location_id] == ""
        value_hash[:_destroy] = true
        elas[key] = value_hash
      end
    end
    p[:event_locations_attributes] = elas
    p
  end

  def process_packlist_ids(p)
    p[:packing_list_ids] = p[:packing_list_ids].reject(&:blank?) if p[:packing_list_ids]
    p
  end

  def event_set_datetimes
    event_set_start
    event_set_end
  end

  def event_set_start
    return unless params[:starts_at_d] && params[:starts_at_t]

    @event.starts_at = ScoutplanUtilities.compose_datetime(
      params[:starts_at_d],
      params[:starts_at_t]
    ).utc
  end

  def event_set_end
    return unless params[:ends_at_d] && params[:ends_at_t]

    @event.ends_at = ScoutplanUtilities.compose_datetime(
      params[:ends_at_d],
      params[:ends_at_t]
    ).utc
  end

  def find_next_and_previous_events
    @next_event = current_unit.events.published.rsvp_required.where("starts_at > ?", @event.starts_at)&.first
    @previous_event = current_unit.events.published.rsvp_required.where("starts_at < ?", @event.starts_at)&.last
  end

  def current_layout
    return "public" unless user_signed_in?
    return "modal_overlay" if action_name == "cancel"

    "application"
  end

  def prepare_turbo_stream
    if params[:before].present?
      earliest_event = current_unit.events.find(params[:before])
      query_starts_at = earliest_event.starts_at.beginning_of_month - 1.month
      query_ends_at = earliest_event.starts_at
    elsif params[:year].present? && params[:month].present?
      query_starts_at = Date.new(params[:year].to_i, params[:month].to_i, 1).beginning_of_month - 1.month
      query_ends_at = query_starts_at.end_of_month.end_of_day
    end

    scope = Event.unscoped.includes([event_locations: :location], :tags, :event_category, :event_rsvps)
    scope = scope.where(unit_id: current_unit.id)
    scope = scope.where("starts_at >= ? AND starts_at < ?", query_starts_at, query_ends_at)
    scope = scope.order(starts_at: :asc)
    scope = scope.listed unless EventPolicy.new(current_member, current_unit).view_drafts?

    @events = scope.all
  end

  def remember_unit_events_path
    session[:events_index_path] = request.original_fullpath
  end

  def scope_for_calendar
    scope = current_unit.events
    scope = scope.listed unless EventPolicy.new(current_member, current_unit).view_drafts?
    scope.where("starts_at BETWEEN ? AND ?", @start_date - 1.week, @end_date + 1.week)
  end

  def scope_for_list
    scope = current_unit.events.includes([event_locations: :location], :tags, :event_category, :event_rsvps)
    scope = if params[:season] == "next"
              scope.where("starts_at BETWEEN ? AND ?", current_unit.next_season_starts_at,
                          current_unit.next_season_ends_at)
            else
              scope.where("starts_at BETWEEN ? AND ?", @start_date.in_time_zone, @end_date.in_time_zone)
            end
    scope = scope.listed unless EventPolicy.new(current_member, current_unit).view_drafts?
    scope.order(starts_at: :asc)
  end

  def scope_for_pdf
    scope = current_unit.events.includes([event_locations: :location], :tags, :event_category, :event_rsvps)
    scope = if params[:season] == "next"
              scope.where("starts_at BETWEEN ? AND ?", current_unit.next_season_starts_at,
                          current_unit.next_season_ends_at)
            else
              scope.where("starts_at BETWEEN ? AND ?", Date.current.beginning_of_month, current_unit.season_ends_at)
            end
    scope = scope.listed unless EventPolicy.new(current_member, current_unit).view_drafts?
    scope.order(starts_at: :asc)
  end

  def scope_for_paged_list
    scope = current_unit.events.future.includes([event_locations: :location], :tags, :event_category, :event_rsvps)
    scope = scope.listed unless EventPolicy.new(current_member, current_unit).view_drafts?
    scope.order(starts_at: :asc)
  end

  def find_spreadsheet_events
    scope = current_unit.events.includes([event_locations: :location], :tags, :event_category, :event_rsvps)
    scope = scope.listed unless EventPolicy.new(current_member, current_unit).view_drafts?
    scope = params[:before].present? ? scope.where("id < ?", params[:before]) : scope.future
    scope.order(starts_at: :asc)
    @events = scope.all
  end

  def find_slow_list_events
    # base query
    scope = current_unit.events.includes([event_locations: :location], :tags, :event_category, :event_rsvps)

    # hide drafts unless member has permission
    scope = scope.listed unless EventPolicy.new(current_member, current_unit).view_drafts?

    # only future events unless past was requested
    scope = params[:before].present? ? scope.where("id < ?", params[:before]) : scope.future

    # sort by date
    scope.order(starts_at: :asc)

    @events = scope.all
  end

  def list_base_scope
    scope = current_unit.events.includes([event_locations: :location], :tags, :event_category, :event_rsvps)
    scope = scope.listed unless EventPolicy.new(current_member, current_unit).view_drafts?
    scope.order(starts_at: :asc)
  end

  def find_list_events
    @start_date = Date.current.beginning_of_month
    @end_date   = (Date.current + 1.year).end_of_year

    # Reach below @start_date so already-past months are in the DOM: _event_month tags them
    # .past-month, CSS hides them, and the toggle reveals them. @start_date drives the header
    # label (the visible range), not the query lower bound.
    past_start = [current_unit.this_season_starts_at, @start_date - PAST_EVENT_LOOKBACK].min

    # Tag-targeted events are filtered out here rather than in the row partial so that the month
    # headers and the category filter badges agree with what actually renders. Loads the relation
    # once; everything below groups the same array.
    @events = list_base_scope.where("starts_at >= ? AND ends_at <= ?", past_start, @end_date)
                             .select { |event| EventPolicy.new(current_member, event).show? }

    # One batch of RSVP numbers for the whole page: EventDashboard would cost six queries a row.
    @rsvp_tally = EventRsvpTally.new(current_unit, @events)

    @events_by_category = @events.group_by(&:category)
    @events_by_month    = @events.group_by { |e| e.starts_at.in_time_zone(current_unit.time_zone).beginning_of_month }
  end

  def find_events_for_chunk
    from = Date.parse(params[:from])
    to   = Date.parse(params[:to])
    @events = list_base_scope.where("starts_at > ? AND starts_at <= ?", from, to)
  end

  def prepare_list_turbo_stream
    from = Date.parse(params[:from])
    to   = Date.parse(params[:to])
    @events = list_base_scope.where("starts_at >= ? AND starts_at < ?", from, to)

    # Calculate the previous season for chaining
    @prev_season_end   = from
    @prev_season_start = season_start_for(from - 1.day)
  end

  def season_start_for(date)
    d = date.beginning_of_month
    d = d.advance(months: -1) until d.month == Seasons::DEFAULT_SEASON_MONTH
    d
  end

  def find_threeup_events
    scope = current_unit.events.includes([event_locations: :location], :tags, :event_category, :event_rsvps)
    scope = scope.listed unless EventPolicy.new(current_member, current_unit).view_drafts?
    scope = scope.where("ends_at > ? AND starts_at < ?", @start_date.beginning_of_month, @end_date)
    scope.order(starts_at: :asc)
    @events = scope.all
  end

  def send_fridge_calendar
    pdf = Pdf::FridgeCalendar.new(current_unit, scope_for_pdf.all)
    send_data(pdf.render, filename: pdf.filename, type: "application/pdf", disposition: "inline")
  end

  def send_event_brief
    pdf = Pdf::EventBrief.new(@event)
    send_data(pdf.render, filename: pdf.filename, type: "application/pdf", disposition: "inline")
  end

  def send_ical
    send_data(@event.to_ical, filename: @event.ical_filename, type: "text/calendar", disposition: "inline")
  end

  def set_calendar_dates
    @current_year  = params[:year]&.to_i || Date.current.year
    @current_month = params[:month]&.to_i || Date.current.month
    @display_month = params[:display_month]&.to_i
    @display_year  = params[:display_year]&.to_i
    @start_date    = Date.new(@current_year, @current_month, 1)
    @end_date      = @start_date.end_of_month.end_of_day
    @next_month    = @end_date.next_month.beginning_of_month
    @last_month    = @start_date.prev_month
  end
end
# rubocop:enable Metrics/ClassLength
# rubocop:enable Metrics/MethodLength
# rubocop:enable Metrics/AbcSize
# rubocop:enable Metrics/CyclomaticComplexity
