module SalariesHelper
  # Row-menu item for paying one staff member (users/staffs listings). Same
  # permission gate as the old POS staffs index (can?(:add, :all)).
  def pay_salary_menu_item(record)
    return unless can?(:add, :all)

    staff_id = record.is_a?(Staff) ? record.id : record.id
    { label: "Pay salary", icon: "fa-hand-holding-dollar", path: new_salary_path(staff_id: staff_id) }
  end
end
