# Renders a blank time slot row for the event form ("Add a time slot"). Nothing is saved
# here; the row is submitted with the event via event_shifts_attributes.
class EventShiftsController < ApplicationController
  def create
    @event_shift = EventShift.new(event_shift_params)
    @event_shift_counter = params[:event_shift_counter].to_i
    @show_headcount = params[:show_headcount] == "true"
  end

  private

  def event_shift_params
    params.fetch(:event_shift, {}).permit(:name, :starts_at, :ends_at)
  end
end
