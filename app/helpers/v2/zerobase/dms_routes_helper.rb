# frozen_string_literal: true

module V2
  module Zerobase
    module DmsRoutesHelper
      def v2_dms_ns
        @pos_setting_sys_type_downcase.presence
      end

      def v2_dms_contracts_path
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("v2_#{ns}_contracts_path")
      rescue NoMethodError
        root_path
      end

      def v2_dms_new_contract_path
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("new_v2_#{ns}_contract_path")
      rescue NoMethodError
        root_path
      end

      def v2_dms_contract_path(contract)
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("v2_#{ns}_contract_path", contract)
      rescue NoMethodError
        root_path
      end

      def v2_dms_edit_contract_path(contract)
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("edit_v2_#{ns}_contract_path", contract)
      rescue NoMethodError
        root_path
      end

      def v2_dms_add_version_contract_path(contract)
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("add_version_v2_#{ns}_contract_path", contract)
      rescue NoMethodError
        root_path
      end

      def v2_dms_contract_types_path
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("v2_#{ns}_contract_types_path")
      rescue NoMethodError
        root_path
      end

      def v2_dms_new_contract_type_path
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("new_v2_#{ns}_contract_type_path")
      rescue NoMethodError
        root_path
      end

      def v2_dms_edit_contract_type_path(contract_type)
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("edit_v2_#{ns}_contract_type_path", contract_type)
      rescue NoMethodError
        root_path
      end

      def v2_dms_contract_type_path(contract_type)
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("v2_#{ns}_contract_type_path", contract_type)
      rescue NoMethodError
        root_path
      end

      def v2_dms_sys_user_contracts_path(sys_user)
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("v2_#{ns}_sys_user_contracts_path", sys_user)
      rescue NoMethodError
        root_path
      end

      def v2_dms_new_sys_user_contract_path(sys_user)
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("new_v2_#{ns}_sys_user_contract_path", sys_user)
      rescue NoMethodError
        root_path
      end

      def v2_dms_staff_contracts_path(staff)
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("v2_#{ns}_staff_contracts_path", staff)
      rescue NoMethodError
        root_path
      end

      def v2_dms_new_staff_contract_path(staff)
        ns = v2_dms_ns
        return root_path if ns.blank?

        v2_route("new_v2_#{ns}_staff_contract_path", staff)
      rescue NoMethodError
        root_path
      end

      def v2_dms_sys_user_path(sys_user)
        ns = v2_dms_ns
        return sys_user_path(sys_user) unless ns

        v2_route("v2_#{ns}_sys_user_path", sys_user)
      rescue NoMethodError
        sys_user_path(sys_user)
      end

      def v2_dms_staff_path(staff)
        ns = v2_dms_ns
        return staff_path(staff) unless ns

        v2_route("v2_#{ns}_staff_path", staff)
      rescue NoMethodError
        staff_path(staff)
      end
    end
  end
end
