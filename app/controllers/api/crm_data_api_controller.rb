module Api
  class CrmDataApiController < ApplicationController
    include ApiTokenAuthenticatable
    # Lead intake (website forms, ad sync) has no user to log in as, so the
    # company token alone is enough here.
    api_token_auth only: [:new, :create], company_token: true

    # POST /api/crm_data_api/create
    # Accepts lead data and creates SysUser (CRM) and Lead (leads module) records
    # through LeadIntake, the same path Lead Automations (Facebook) use.
    def create
      begin
        # Merge nested (crm_data / lead / contact) with top-level keys so e.g. lead_source_id
        # at the root is not lost when the payload also uses a crm_data hash.
        result = LeadIntake.call(merged_lead_input)
        sys_user = result.sys_user
        pos_lead = result.lead

        if result.success?
          render json: {
            status: 'success',
            message: 'Lead created successfully',
            id: sys_user.id,
            code: sys_user.code,
            name: sys_user.name,
            lead_id: pos_lead.id,
            lead_code: pos_lead.code,
            lead_name: pos_lead.name
          }, status: :created
        else
          render json: {
            status: 'error',
            message: 'Failed to create lead',
            errors: result.errors
          }, status: :unprocessable_entity
        end
      rescue StandardError => e
        render json: {
          status: 'error',
          message: 'An error occurred',
          error: e.message
        }, status: :internal_server_error
      end
    end

    # Alias for backward compatibility
    def new
      create
    end

    private

    def merged_lead_input
      p = params.to_unsafe_h.with_indifferent_access
      nested = {}.with_indifferent_access
      %i[crm_data lead contact].each do |key|
        next if p[key].blank?

        hash = p[key].respond_to?(:to_unsafe_h) ? p[key].to_unsafe_h : p[key]
        nested.merge!(hash.with_indifferent_access)
      end
      top = p.except(:crm_data, :lead, :contact, :controller, :action, :format)
      top.merge(nested)
    end
  end
end
