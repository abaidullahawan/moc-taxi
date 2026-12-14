# frozen_string_literal: true

module V2::Zerobase::FollowUpsHelper
  def follow_up_followable_display_name(follow_up)
    f = follow_up.followable
    if f.nil?
      follow_up.followable_type.to_s
    elsif f.respond_to?(:name) && f.name.present?
      f.name
    else
      "#{follow_up.followable_type} ##{follow_up.followable_id}"
    end
  end

  # Returns URL path to the v2 show page for the follow-up's reminder_type, or nil if not routable.
  def follow_up_reminder_detail_path(follow_up, sys_type)
    return nil if follow_up.followable_id.blank?

    rt = follow_up.reminder_type.to_s
    return nil if rt.blank?

    v2_route("v2_#{sys_type}_#{rt.singularize}_path", follow_up.followable_id)
  rescue NoMethodError
    nil
  end
end
