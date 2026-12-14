module V2::Pos::LogsHelper
	def log_row_class(log)
		case log.event
		when 'destroy' then 'follow_up_color'
		when 'update'  then 'cms-table-row1'
		else 'bg-light'
		end
	end	  	
end
