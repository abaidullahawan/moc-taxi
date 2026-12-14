module V2
  module Concerns
    module CallLogs
      extend ActiveSupport::Concern

      def default_call_logs_report(model_name, ransack_object)
        ransack_object.result.group(:call_type).count.transform_keys(&:to_s)
      end

      def incoming_calls_report(model_name, ransack_object)
        raw_data = ransack_object.result.where(call_type: 0)
                                .group("DATE(called_at)")
                                .order("DATE(called_at)")
                                .count
        raw_data.transform_keys(&:to_s)
      end

      def outgoing_calls_report(model_name, ransack_object)
        raw_data = ransack_object.result.where(call_type: 1)
                                .group("DATE(called_at)")
                                .order("DATE(called_at)")
                                .count
        raw_data.transform_keys(&:to_s)
      end

      def missed_calls_report(model_name, ransack_object)
        raw_data = ransack_object.result.where(call_type: 2)
                                .group("DATE(called_at)")
                                .order("DATE(called_at)")
                                .count
        raw_data.transform_keys(&:to_s)
      end

      def today_call_logs(model_name, ransack_object)
        model = model_name.constantize
        today_range = Date.current.all_day
        model.where(called_at: today_range)
             .group(:call_type)
             .count
             .transform_keys(&:to_s)
      end

      def call_volume_trends(model_name, ransack_object)
        raw_data = ransack_object.result
                                .group("DATE(called_at)")
                                .order("DATE(called_at)")
                                .count
        raw_data.transform_keys(&:to_s)
      end

      def calls_by_type_summary(model_name, ransack_object)
        ransack_object.result.group(:call_type).count.transform_keys(&:to_s)
      end

      def calls_per_staff(model_name, ransack_object)
        raw_data = ransack_object.result
                                .joins("LEFT JOIN users ON users.id = call_logs.user_id")
                                .group("COALESCE(users.name, 'Unknown')")
                                .count
        raw_data.transform_keys(&:to_s)
      end

      def calls_per_crm_contact(model_name, ransack_object)
        raw_data = ransack_object.result
                                .joins("LEFT JOIN sys_users ON sys_users.id = call_logs.sys_user_id")
                                .group("COALESCE(sys_users.name, 'Unknown')")
                                .count
        raw_data.transform_keys(&:to_s)
      end

      def most_contacted_numbers(model_name, ransack_object)
        ransack_object.result
                      .where.not(phone_number: [nil, ''])
                      .group(:phone_number)
                      .order(Arel.sql("COUNT(*) DESC"))
                      .limit(20)
                      .count
                      .transform_keys(&:to_s)
      end

      def average_call_duration_by_type(model_name, ransack_object)
        raw_data = ransack_object.result.group(:call_type).average(:duration)
        raw_data.transform_keys(&:to_s).transform_values { |v| v.to_f.round(2) }
      end

      def long_calls_over_five_minutes(model_name, ransack_object)
        raw_data = ransack_object.result
                                .where("duration > ?", 300)
                                .group("DATE(called_at)")
                                .order("DATE(called_at)")
                                .count
        raw_data.transform_keys(&:to_s)
      end

      def short_calls_under_thirty_seconds(model_name, ransack_object)
        raw_data = ransack_object.result
                                .where("duration < ?", 30)
                                .group("DATE(called_at)")
                                .order("DATE(called_at)")
                                .count
        raw_data.transform_keys(&:to_s)
      end

      def calls_without_notes(model_name, ransack_object)
        raw_data = ransack_object.result
                                .where("notes IS NULL OR notes = ''")
                                .group(:call_type)
                                .count
        raw_data.transform_keys(&:to_s)
      end

      def active_callers_last_thirty_days(model_name, ransack_object)
        model = model_name.constantize
        window = 30.days.ago.beginning_of_day..Time.zone.now.end_of_day
        model.where(called_at: window)
             .where.not(phone_number: [nil, ''])
             .group(:phone_number)
             .order(Arel.sql("COUNT(*) DESC"))
             .limit(50)
             .count
             .transform_keys(&:to_s)
      end

      def inactive_contacts_last_ninety_days(model_name, ransack_object)
        cutoff = 90.days.ago

        recent_contact_ids = CallLog.where("called_at >= ?", cutoff)
                                    .where.not(sys_user_id: nil)
                                    .distinct
                                    .pluck(:sys_user_id)

        inactive_contacts = SysUser.where.not(id: recent_contact_ids)
                                   .limit(50)
                                   .pluck(:id, :name)

        inactive_contacts.each_with_object({}) do |(id, name), hash|
          hash[(name.presence || "SysUser ##{id}").to_s] = 0
        end
      end
    end
  end
end
