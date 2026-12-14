# frozen_string_literal: true

# 301s from legacy flat /v2/sales, /v2/crm_summary, and /v2crm_summaries to the
# namespaced /v2/:pos_type/sales and /v2/:pos_type/crm_summary routes.
class V2::LegacyRedirectsController < ApplicationController
  CRM_COLLECTION = %w[calendar_month calendar_day comparison dashboard today_followups].freeze

  def sales
    return redirect_to(root_path) if @pos_setting_sys_type_downcase.blank?

    redirect_to send("v2_#{@pos_setting_sys_type_downcase}_sales_path"), status: 301, allow_other_host: false
  end

  def crm_summary
    return redirect_to(root_path) if @pos_setting_sys_type_downcase.blank?

    redirect_to send("v2_#{@pos_setting_sys_type_downcase}_crm_summary_index_path"), status: 301, allow_other_host: false
  end

  def crm_summary_collection
    redirect_to_crm_collection(params[:collection_action])
  end

  def from_v2crm_summaries
    crm_summary
  end

  def from_v2crm_summaries_action
    redirect_to_crm_collection(params[:action_name])
  end

  private

  def redirect_to_crm_collection(action)
    return head :not_found unless CRM_COLLECTION.include?(action.to_s)
    return redirect_to(root_path) if @pos_setting_sys_type_downcase.blank?

    helper = "#{action}_v2_#{@pos_setting_sys_type_downcase}_crm_summary_index_path"
    target = if params[:format].present?
               send(helper, format: params[:format])
             else
               send(helper)
             end
    redirect_to target, status: 301, allow_other_host: false
  end
end
