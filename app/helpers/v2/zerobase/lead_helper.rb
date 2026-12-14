# frozen_string_literal: true

# Lead Helper
module V2::Zerobase::LeadHelper
  # Merge Ransack +q+ predicates for drill-down links on the leads index.
  def v2_leads_path_with_q(extra_q = {})
    base =
      if params[:q].present?
        params[:q].respond_to?(:to_unsafe_h) ? params[:q].to_unsafe_h : params[:q].to_h
      else
        {}
      end
    merged = base.stringify_keys.merge(extra_q.stringify_keys)
    send("v2_#{@pos_setting_sys_type_downcase}_leads_path", q: merged)
  end

  def get_data_for_lead_csv
    temp = []
    @model_listing.each do |lead|
      if lead.cms_data.present?
        data1 = lead.name
        data2 = User.find_by(id: lead.assigned_to_id)&.name
        data3 = lead.cms_data.try(:[], 'project_name')
        data4 = lead.cms_data.try(:[], 'category')
        data5 = lead.cms_data.try(:[], 'client_status')
        data6 = lead.ntn
        data7 = lead.occupation
        data8 = lead.created_at&.strftime('%d-%m-%Y')
        temp.push([data1, data2, data3, data4, data5, data6, data7, data8])
      end
    end
    return temp
  end

  def sorted_lead_data
    @sorted_data = []
    @q.result.each do |lead|
      @sorted_data << {
        name: lead.name,
        agent_name: User.find_by(id: lead.assigned_to_id)&.name,
        short_details: lead.occupation,
        plot_size: lead.ntn,
        cms_data: lead.cms_data,
        created_at: lead.created_at.strftime("%d-%m-%y-%H:%M"),
      }
    end
  end

  def get_data_for_lead_export
    temp = []
    @model_listing.each do |lead|
      if lead.cms_data.present?
        data1 = lead.id
        data2 = lead.occupation
        data3 = lead.name
        data4 = lead.assigned_to_id
        data5 = lead.code
        data6 = lead.ntn
        data7 = lead.cms_data.try(:[], 'project_name')
        data8 = lead.cms_data.try(:[], 'client_type')
        data9 = lead.cms_data.try(:[], 'client_status')
        data10 = lead.cms_data.try(:[], 'category')
        data11 = lead.cms_data.try(:[], 'deal_status')
        data12 = lead.cms_data.try(:[], 'source')
        temp.push([data1, data2, data3, data4, data5, data6, data7, data8, data9, data10,
          data11, data12
        ])
      end
    end
    return temp
  end
end

