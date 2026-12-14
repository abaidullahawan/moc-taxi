# Product — Relation Diagram (Full Flow)

POS / inventory system. Below are two views: an **ER diagram** (associations + keys)
and a **flow diagram** (product lifecycle: creation → purchase → inventory → sale → returns).

## 1. Entity-Relationship Diagram

```mermaid
erDiagram
    PRODUCT_CATEGORY      ||--o{ PRODUCT : "has_many"
    PRODUCT_CATEGORY      ||--o{ PRODUCT_SUB_CATEGORY : "has_many"
    PRODUCT_SUB_CATEGORY  ||--o{ PRODUCT : "has_many"
    PRODUCT_GROUP         ||--o{ PRODUCT : "has_many"
    ITEM_TYPE             ||--o{ PRODUCT : "has_many"
    RAW_PRODUCT           ||--o{ PRODUCT : "optional"

    PRODUCT ||--o{ ORDER_ITEM : "has_many"
    PRODUCT ||--o{ PURCHASE_SALE_ITEM : "has_many"
    PRODUCT ||--o{ PRODUCT_STOCK : "has_many"
    PRODUCT ||--o{ PRODUCT_STOCK_EXCHANGE : "product_recipient_id"
    PRODUCT ||--o{ PRODUCT_WARRANTY : "has_many"
    PRODUCT ||--o{ SERIAL_NUMBER : "has_many"
    PRODUCT ||--o| STAFF_DEAL : "has_one"
    PRODUCT ||--o{ MARKER : "has_many"

    ORDER ||--o{ ORDER_ITEM : "has_many (dependent destroy)"
    ORDER ||--o{ PURCHASE_SALE_DETAIL : "has_many"
    ORDER_ITEM }o--|| PRODUCT : "belongs_to (optional)"
    ORDER_ITEM }o--o| ITEM : "belongs_to (optional)"

    PURCHASE_SALE_DETAIL ||--o{ PURCHASE_SALE_ITEM : "has_many (dependent destroy)"
    PURCHASE_SALE_DETAIL ||--o{ PRODUCT_WARRANTY : "has_many"
    PURCHASE_SALE_ITEM }o--|| PRODUCT : "belongs_to (optional)"
    PURCHASE_SALE_ITEM }o--o| ITEM : "belongs_to (optional)"

    PRODUCT_WARRANTY ||--o{ SERIAL_NUMBER : "has_many (dependent destroy)"

    ACCOUNT ||--o{ ORDER : "has_many"
    ACCOUNT ||--o{ PURCHASE_SALE_DETAIL : "has_many"
    STAFF   ||--o{ STAFF_DEAL : "has_many"
    STAFF   ||--o{ PURCHASE_SALE_DETAIL : "optional"

    PRODUCT {
        int    id
        int    product_category_id FK
        int    product_sub_category_id FK
        int    product_group_id FK
        int    item_type_id FK
        int    raw_product_id FK
        decimal cost
        decimal sale
        decimal stock
        decimal size_1_to_13
        int    minimum
        int    optimal
        int    maximum
    }
    ORDER_ITEM {
        int    order_id FK
        int    product_id FK
        int    item_id FK
        decimal quantity
        decimal cost_price
        decimal sale_price
        enum   transaction_type "Purchase|Sale|Inward|Outward"
        enum   status "booked|open|secure|only_booked"
    }
    PURCHASE_SALE_ITEM {
        int    purchase_sale_detail_id FK
        int    product_id FK
        int    item_id FK
        decimal quantity
        decimal remaining_quantity
        decimal extra_quantity
        decimal cost_price
        decimal sale_price
        enum   transaction_type "Purchase|Sale|SaleReturn|PurchaseReturn"
    }
    PRODUCT_STOCK {
        int    product_id FK
        decimal in_stock
        decimal out_stock
        decimal stock
        decimal cost_price
        decimal sale_price
    }
    PRODUCT_STOCK_EXCHANGE {
        int    product_id FK
        int    product_recipient_id FK
        decimal quantity
    }
    PRODUCT_WARRANTY {
        int    product_id FK
        int    purchase_sale_detail_id FK
        text   serial
    }
    SERIAL_NUMBER {
        int    product_id FK
        int    product_warranty_id FK
        string title
        string serial_type
    }
```

## 2. Product Lifecycle Flow

```mermaid
flowchart TD
    subgraph CATALOG["1 · Catalog / Setup"]
        PC[ProductCategory] --> PSC[ProductSubCategory]
        PC --> P[Product]
        PSC --> P
        PG[ProductGroup] --> P
        IT[ItemType] --> P
        RP[RawProduct] -.optional.-> P
    end

    subgraph PURCHASE["2 · Purchase (stock IN)"]
        PO[Order<br/>transaction_type: Purchase] --> POI[OrderItem]
        PSDp[PurchaseSaleDetail<br/>Purchase / InWard] --> PSIp[PurchaseSaleItem]
        POI --> P
        PSIp --> P
    end

    subgraph INV["3 · Inventory"]
        P --> PSTK[ProductStock<br/>in/out/stock history]
        P --> PSE[ProductStockExchange<br/>product → product transfer]
    end

    subgraph SALE["4 · Sale (stock OUT)"]
        SO[Order<br/>transaction_type: Sale] --> SOI[OrderItem]
        PSDs[PurchaseSaleDetail<br/>Sale / OutWard] --> PSIs[PurchaseSaleItem]
        SOI --> P
        PSIs --> P
    end

    subgraph RET["5 · Returns / Adjust"]
        PSIr[PurchaseSaleItem<br/>SaleReturn / PurchaseReturn]
    end

    subgraph WAR["6 · Warranty / Serials"]
        PSDp --> PW[ProductWarranty]
        PSDs --> PW
        P --> PW
        PW --> SN[SerialNumber]
    end

    subgraph FIN["7 · Financial"]
        PSDp --> PAY[Payment]
        PSDs --> PAY
        PSDp --> LB[LedgerBook]
        PSDs --> LB
        LB --> ACC[Account balance]
    end

    PSIp -. after_create<br/>create_item_stock .-> STKUP{{Product.stock +<br/>cost weighted avg<br/>size_1..13 +}}
    PSIs -. after_create<br/>create_item_stock .-> STKDN{{Product.stock −<br/>size_1..13 −}}
    PSIr -. reverse .-> STKUP
    STKUP --> PSTK
    STKDN --> PSTK
```

## Key mechanics

- **Two parallel transaction systems** share the same `Product`:
  - `Order` + `OrderItem` (booking/order workflow)
  - `PurchaseSaleDetail` + `PurchaseSaleItem` (the actual stock-moving ledger).
- **Stock is mutated by callbacks on `PurchaseSaleItem`**: `after_create :create_item_stock`
  raises/lowers `Product.stock`, the `size_1..size_13` buckets, and recomputes cost
  (weighted average); `after_destroy :destroy_item_stock` reverses it.
- `transaction_type` / `purchase_sale_type` enums decide direction (in vs out, sale vs return).
- `ProductStock` is the historical audit trail; `Product.stock` is the live quantity.
- Warranty/serial tracking branches off `PurchaseSaleDetail` → `ProductWarranty` → `SerialNumber`.
