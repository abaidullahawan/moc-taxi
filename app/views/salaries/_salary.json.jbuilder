# teacher_id / school_branch_id are not salaries columns: extracting them
# raised after the payment was saved, so "Pay salaries" (advance_all, which
# posts as JSON) reported every row it had just paid as failed.
json.extract! salary, :id, :staff_id, :payment_type, :paid_salary, :advance, :leaves_in_month, :account_id, :comment, :created_at, :updated_at
json.booked_amount salary.booked_amount
json.url salary_url(salary, format: :json)
