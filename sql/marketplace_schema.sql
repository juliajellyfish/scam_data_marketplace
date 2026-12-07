-- =====================================================================
-- AIE313 Mini Project : ส่วนรายงานผู้เสียหาย + Data Marketplace (10 ตาราง)
-- marketplace_schema.sql : CREATE TABLE + Constraint + Index
-- ตารางของ Marketplace ขึ้นต้นด้วย marketplace_ เพื่อแยกจากตารางของเว็บเกม
-- ผู้รับผิดชอบ: จูเลีย อือรึเยอลา 1670902855
--
-- ลำดับการรันของกลุ่ม:
--   1) SQL ของเพื่อน (users, scam_categories, scam_scenarios, ...)
--   2) ไฟล์นี้
--   3) friend_updates.sql (role ใหม่, auth_id, scenario_source_reports)
--   4) marketplace_seed_data.sql (ข้อมูลจำลอง) -> marketplace_rls_policies.sql (RLS + trigger + ฟังก์ชันสิทธิ์)
--   5) marketplace_chat_agent_update.sql -> marketplace_form_update.sql (คอลัมน์เพิ่มของ scam_reports: tactics, scammer_bank, ai_drafted ...)
--   6) marketplace_dashboard_views.sql (Views)  แล้ว analysis_queries.sql (SQL วิเคราะห์)
--   (marketplace_rename_tables.sql ใช้เฉพาะฐานข้อมูลเดิมที่ยังใช้ชื่อตารางแบบไม่มี marketplace_)
--
-- ใช้ตารางของเพื่อน 2 ตาราง:  users(id)  และ  scam_categories(id)
-- ลำดับการสร้าง: ตารางแม่ก่อน ตารางลูกทีหลัง
-- =====================================================================


-- 1) scam_reports : รายงานประสบการณ์จริงจากผู้เสียหาย / การลงพื้นที่ (ต้นทางข้อมูลของทั้งกลุ่ม)
--    ส่วน Marketplace นำไปขาย, ส่วนของเพื่อนนำไปให้ GenAI แปลงเป็นโจทย์
--    ใช้ได้เฉพาะแถวที่ consent_to_share = true และ status = 'verified'
CREATE TABLE IF NOT EXISTS scam_reports (
    report_id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id            bigint        NOT NULL REFERENCES users(id),        -- ผู้แจ้ง หรือเจ้าหน้าที่ลงพื้นที่
    category_id        bigint        NOT NULL REFERENCES scam_categories(id),
    scammer_phone      text,
    scammer_account_no text,
    incident_date      timestamptz   NOT NULL,
    description        text          NOT NULL,
    loss_amount        numeric(12,2) NOT NULL DEFAULT 0 CHECK (loss_amount >= 0),
    status             text          NOT NULL DEFAULT 'pending'
                       CHECK (status IN ('pending', 'verified', 'rejected')),
    source_type        text          NOT NULL
                       CHECK (source_type IN ('user_shared', 'field_survey')),
    consent_to_share   boolean       NOT NULL DEFAULT false,
    consent_at         timestamptz,
    created_at         timestamptz   NOT NULL DEFAULT now(),
    CHECK (consent_to_share = false OR consent_at IS NOT NULL)          -- ยินยอมต้องมีเวลาที่ยินยอม
);


-- 2) scam_evidences : หลักฐานแนบ (สลิป, ภาพแคปหน้าจอ) — ไม่ถูกนำไปขาย เพราะมีข้อมูลส่วนตัว
CREATE TABLE IF NOT EXISTS scam_evidences (
    evidence_id  bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    report_id    bigint      NOT NULL REFERENCES scam_reports(report_id) ON DELETE CASCADE,
    file_path    text        NOT NULL,          -- path ใน Supabase Storage
    file_type    text        NOT NULL CHECK (file_type IN ('image', 'pdf', 'audio', 'video')),
    uploaded_at  timestamptz NOT NULL DEFAULT now()
);


-- 3) marketplace_datasets : แคตตาล็อกชุดข้อมูล (สินค้า)
CREATE TABLE IF NOT EXISTS marketplace_datasets (
    dataset_id    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    dataset_title text          NOT NULL,
    category_id   bigint        NOT NULL REFERENCES scam_categories(id),
    description   text,
    file_format   text          NOT NULL CHECK (file_format IN ('CSV', 'JSON')),
    license_type  text          NOT NULL CHECK (license_type IN ('research', 'commercial')),
    price         numeric(10,2) NOT NULL CHECK (price >= 0),
    version       text          NOT NULL DEFAULT 'v1.0',
    is_published  boolean       NOT NULL DEFAULT false,
    created_by    bigint        NOT NULL REFERENCES users(id),
    created_at    timestamptz   NOT NULL DEFAULT now()
);


-- 4) marketplace_dataset_records : ชุดข้อมูลประกอบด้วยรายงานใดบ้าง (M:N)
CREATE TABLE IF NOT EXISTS marketplace_dataset_records (
    dataset_id  bigint      NOT NULL REFERENCES marketplace_datasets(dataset_id) ON DELETE CASCADE,
    report_id   bigint      NOT NULL REFERENCES scam_reports(report_id),
    added_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (dataset_id, report_id)
);


-- 5) marketplace_purchases : การสั่งซื้อ
CREATE TABLE IF NOT EXISTS marketplace_purchases (
    purchase_id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    client_user_id     bigint        NOT NULL REFERENCES users(id),
    dataset_id         bigint        NOT NULL REFERENCES marketplace_datasets(dataset_id),
    purchase_date      timestamptz   NOT NULL DEFAULT now(),
    price_paid         numeric(10,2) NOT NULL CHECK (price_paid >= 0),
    license_expires_at timestamptz,
    status             text          NOT NULL DEFAULT 'pending'
                       CHECK (status IN ('pending', 'paid', 'cancelled', 'refunded')),
    CHECK (license_expires_at IS NULL OR license_expires_at > purchase_date)
);


-- 6) marketplace_payments : การชำระเงิน (1 คำสั่งซื้อจ่ายได้หลายครั้ง)
CREATE TABLE IF NOT EXISTS marketplace_payments (
    payment_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    purchase_id  bigint        NOT NULL REFERENCES marketplace_purchases(purchase_id) ON DELETE CASCADE,
    amount       numeric(10,2) NOT NULL CHECK (amount > 0),
    method       text          NOT NULL CHECK (method IN ('card', 'bank_transfer', 'promptpay')),
    status       text          NOT NULL CHECK (status IN ('success', 'failed')),
    paid_at      timestamptz   NOT NULL DEFAULT now()
);


-- 7) marketplace_api_keys : กุญแจสำหรับดึงข้อมูลผ่าน API (เก็บเฉพาะ hash)
CREATE TABLE IF NOT EXISTS marketplace_api_keys (
    key_id      bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id     bigint      NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    key_prefix  text        NOT NULL,
    key_hash    text        NOT NULL UNIQUE,
    is_active   boolean     NOT NULL DEFAULT true,
    created_at  timestamptz NOT NULL DEFAULT now(),
    revoked_at  timestamptz,
    CHECK (revoked_at IS NULL OR revoked_at >= created_at)
);


-- 8) marketplace_download_logs : บันทึกการดาวน์โหลด / เรียก API ทุกครั้ง
CREATE TABLE IF NOT EXISTS marketplace_download_logs (
    log_id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    purchase_id    bigint      NOT NULL REFERENCES marketplace_purchases(purchase_id),
    key_id         bigint      REFERENCES marketplace_api_keys(key_id),   -- NULL = ดาวน์โหลดผ่านเว็บ
    access_type    text        NOT NULL CHECK (access_type IN ('download', 'api')),
    rows_returned  integer     NOT NULL CHECK (rows_returned >= 0),
    accessed_at    timestamptz NOT NULL DEFAULT now(),
    CHECK (access_type = 'download' OR key_id IS NOT NULL)    -- เรียก api ต้องระบุ key
);


-- 9) marketplace_dataset_reviews : รีวิวและคะแนนจากลูกค้า
CREATE TABLE IF NOT EXISTS marketplace_dataset_reviews (
    review_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    dataset_id  bigint      NOT NULL REFERENCES marketplace_datasets(dataset_id) ON DELETE CASCADE,
    user_id     bigint      NOT NULL REFERENCES users(id),
    rating      smallint    NOT NULL CHECK (rating BETWEEN 1 AND 5),
    comment     text,
    created_at  timestamptz NOT NULL DEFAULT now(),
    UNIQUE (dataset_id, user_id)                               -- 1 คนรีวิวได้ 1 ครั้งต่อชุด
);


-- 10) marketplace_chat_logs : ประวัติแชท AI (Bonus: chat_logs)
CREATE TABLE IF NOT EXISTS marketplace_chat_logs (
    log_id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id          bigint      NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    conversation_id  uuid        NOT NULL,                 -- 1 บทสนทนา = หลายข้อความ
    role             text        NOT NULL CHECK (role IN ('user', 'assistant')),
    content          text        NOT NULL,
    tools_used       text[],                               -- ชื่อ Tool ที่ AI เรียก
    evidence         jsonb,                                -- SQL + ตารางผลลัพธ์ที่ใช้ตอบ
    pending_action   jsonb,                                -- คำสั่งแก้ข้อมูลที่รอผู้ใช้กดยืนยัน
    user_role        text,
    created_at       timestamptz NOT NULL DEFAULT now()
);


-- Index บนคอลัมน์ FK ที่ใช้ JOIN บ่อย (Postgres ไม่สร้างให้อัตโนมัติ)
CREATE INDEX IF NOT EXISTS idx_reports_category       ON scam_reports(category_id);
CREATE INDEX IF NOT EXISTS idx_reports_user           ON scam_reports(user_id);
CREATE INDEX IF NOT EXISTS idx_evidences_report       ON scam_evidences(report_id);
CREATE INDEX IF NOT EXISTS idx_datasets_category      ON marketplace_datasets(category_id);
CREATE INDEX IF NOT EXISTS idx_dataset_records_report ON marketplace_dataset_records(report_id);
CREATE INDEX IF NOT EXISTS idx_purchases_client       ON marketplace_purchases(client_user_id);
CREATE INDEX IF NOT EXISTS idx_purchases_dataset      ON marketplace_purchases(dataset_id);
CREATE INDEX IF NOT EXISTS idx_payments_purchase      ON marketplace_payments(purchase_id);
CREATE INDEX IF NOT EXISTS idx_download_logs_purchase ON marketplace_download_logs(purchase_id);
CREATE INDEX IF NOT EXISTS idx_chat_logs_conversation   ON marketplace_chat_logs(conversation_id);
