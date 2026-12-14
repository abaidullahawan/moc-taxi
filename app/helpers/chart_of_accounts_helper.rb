module ChartOfAccountsHelper
  def get_data_for_coa_pdf(data)
		@hierarchy_data = data.map { |chart_of_account| ChartOfAccount.build_hierarchy(chart_of_account) }
	end

  def render_children(children, depth = 1)
    children.map do |child|
      css_class = case depth
                  when 1
                    "Child"
                  else
                    "Grand-Child"
                  end
      heading_tag = depth == 1 ? :h3 : :h4
      content_tag(:tr, class: css_class) do
        concat content_tag(:td, content_tag(heading_tag, child[:code]), class: "text-left")
        concat content_tag(:td, content_tag(heading_tag, child[:title]), class: "text-left")
        concat content_tag(:td, content_tag(heading_tag, child[:parent]), class: "text-center")
        concat content_tag(:td, content_tag(heading_tag, child[:status]), class: "text-center")
        concat content_tag(:td, content_tag(heading_tag, child[:nature]), class: "text-center")
        concat content_tag(:td, content_tag(heading_tag, child[:area]), class: "text-center")
        concat content_tag(:td, content_tag(heading_tag, child[:credit]), class: "text-center")
        concat content_tag(:td, content_tag(heading_tag, child[:debit]), class: "text-center")
        concat content_tag(:td, content_tag(heading_tag, child[:balance]), class: "text-center")

      end +
      (child[:children].present? ? render_children(child[:children], depth + 1) : nil)
    end.join.html_safe
  end

  def get_data_for_coa_csv(coa)
		temp = []
		coa.each do |data|
			first = data.id
			second = data.title
			third = data.parent&.title
      forth = data.code
			fifth = data.nature
			sixth = data.area
      seventh = data.chart_of_account_links.map { |link| link.chartable&.get_credit }.sum
      eigth = data.chart_of_account_links.map { |link| link.chartable&.get_debit }.sum
      nine = data.chart_of_account_links.map { |link| link.chartable&.get_balance }.sum
			temp.push([first, second, third, forth, fifth, sixth, seventh, eigth, nine])
		end
		return temp
	end
end
