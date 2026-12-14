# frozen_string_literal: true

# CRM Helper
module CrmHelper
	# [match in the source title (lower case), Font Awesome classes, colour].
	# First match wins, so "facebook messenger" lands on Messenger.
	LEAD_SOURCE_ICONS = [
		['whats',     'fab fa-whatsapp',           '#25d366'],
		['messenger', 'fab fa-facebook-messenger', '#0084ff'],
		['facebook',  'fab fa-facebook',           '#1877f2'],
		['insta',     'fab fa-instagram',          '#e1306c'],
		['youtube',   'fab fa-youtube',            '#ff0000'],
		['tiktok',    'fab fa-tiktok',             'currentColor'],
		['google',    'fab fa-google',             '#4285f4'],
		['linkedin',  'fab fa-linkedin',           '#0a66c2'],
		['twitter',   'fab fa-x-twitter',          'currentColor'],
		['website',   'fas fa-globe',              '#0ea5e9'],
		['web',       'fas fa-globe',              '#0ea5e9'],
		['refer',     'fas fa-user-group',         '#8b5cf6'],
		['walk',      'fas fa-person-walking',     '#f59e0b'],
		['event',     'fas fa-calendar-check',     '#14b8a6'],
		['call',      'fas fa-phone',              '#22c55e'],
		['sms',       'fas fa-comment-sms',        '#64748b'],
		['email',     'fas fa-envelope',           '#64748b']
	].freeze

	# A lead source as its icon (the title is the tooltip and the screen-reader
	# text). A source with no known icon -- "Others", a company's own -- stays
	# as its name, so nothing turns into an anonymous symbol.
	def lead_source_badge(source)
		title = source&.title.to_s.strip
		return content_tag(:span, '—', class: 'crm-muted') if title.blank?

		# titleize splits "WhatsApp" / "YouTube" into "Whats App" / "You Tube":
		# a name that already has inner capitals is kept as written.
		label = title.match?(/[a-z][A-Z]/) ? title : title.titleize
		key = title.downcase
		match = LEAD_SOURCE_ICONS.find { |needle, _, _| key.include?(needle) }
		return label unless match

		content_tag(:span, class: 'crm-source-icon', title: label) do
			content_tag(:i, '', class: match[1], style: "color: #{match[2]}", 'aria-hidden': true) +
				content_tag(:span, label, class: 'crm-sr-only')
		end
	end
	def get_data_for_crm_csv
		temp=[]
		@sys_user.each do |sys_user|
			if sys_user.cms_data.present?
				data1 = sys_user.name
				data2 = User.find_by(id: sys_user.credit_status)&.name
				data3 = sys_user.cms_data.try(:[], 'project_name')
				data4 = sys_user.cms_data.try(:[], 'category')
				data5 = sys_user.cms_data.try(:[], 'client_status')
				data6 = sys_user.ntn
				data7 = sys_user.gst
				data8 = sys_user.created_at&.strftime('%d-%m-%Y')
				temp.push([data1, data2, data3, data4, data5, data6, data7, data8
					])
			end
		end
		return temp
	end

	def sorted_data
    @sorted_data = []
    @q.result.each do |d|
      @sorted_data << {
                        name: d.name,
												agent_name: User.find_by(id: d.credit_status)&.name,
												short_details: d.gst,
												plot_size: d.ntn,
                        cms_data: d.cms_data,
												created_at: d.created_at.strftime("%d-%m-%y-%H:%M"),
                       }
    end
  end

	def get_data_for_crm_export
		temp = []
		@sys_user.each do |sys_user|
			if sys_user.cms_data.present?
				data1 = sys_user.id
				data2 = sys_user.occupation
				data3 = sys_user.name
				data4 = sys_user.credit_status
				data5 = sys_user.gst
				data6 = sys_user.ntn
				data7 = sys_user.cms_data.try(:[], 'project_name')
				data8 = sys_user.cms_data.try(:[], 'client_type')
				data9 = sys_user.cms_data.try(:[], 'client_status')
				data10 = sys_user.cms_data.try(:[], 'category')
				data11 = sys_user.cms_data.try(:[], 'deal_status')
				data12 = sys_user.cms_data.try(:[], 'source')
				temp.push([data1, data2, data3, data4, data5, data6, data7, data8, data9, data10,
					data11, data12
					])
			end
		end
		return temp
	end
end
