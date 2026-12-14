class AddTypeIdToPayment < ActiveRecord::Migration[6.1]
  def change
    add_column :payments, :transaction_type, :integer
    add_column :payments, :transfer_id, :integer
    Payment.unscoped.where(paymentable_type:"LedgerBook").update_all(transaction_type: "LedgerBook")
    Payment.unscoped.where(paymentable_type:"StaffLedgerBook").update_all(transaction_type: "StaffLedgerBook")
    Payment.unscoped.where(paymentable_type:"Transfer").update_all(transaction_type: "Transfer")
    Payment.unscoped.where(paymentable_type:"ExpenseEntry").update_all(transaction_type: "ExpenseEntry")
    Payment.unscoped.where(paymentable_type:"Order").update_all(transaction_type: "Order")
    Payment.unscoped.where(paymentable_type:"PurchaseSaleDetail").update_all(transaction_type: "PurchaseSaleDetail")
    Payment.unscoped.where(paymentable_type:"Salary").update_all(transaction_type: "Salary")
    Payment.unscoped.where(paymentable_type:"SalaryDetail").update_all(transaction_type: "SalaryDetail")
    Payment.unscoped.where(paymentable_type:"Investment").update_all(transaction_type: "Investment")
    Payment.unscoped.where(paymentable_type:"Expense").update_all(transaction_type: "Expense")
    Payment.unscoped.where(paymentable_type:nil).update_all(transaction_type:"Transfer")
  end
end
