-- INATrace public-label and file-storage mock data
--
-- Run MOCKUP_INATRACE.sql first, then run scripts/load-mockup-assets.sh with
-- the application's INATrace.fileStorage.root before exercising downloads.
-- This script creates a published and an unpublished label, feedback, a logo
-- image and a public quality-report document.
--
-- Do not load in production.

SET NAMES utf8mb4;
SET time_zone = '+00:00';
SET @mock_now = UTC_TIMESTAMP(6);

START TRANSACTION;

SET @mock_company_id := (SELECT `id` FROM `Company` WHERE `name` = 'Mock INATrace Café' LIMIT 1);
SET @mock_product_id := (SELECT `id` FROM `Product` WHERE `company_id` = @mock_company_id AND `name` = 'Café Serra Azul Mock' LIMIT 1);
SET @mock_published_label_id := (SELECT `id` FROM `ProductLabel` WHERE `uuid` = 'mockcafeserraazul2026' LIMIT 1);
SET @mock_published_content_id := (SELECT `content_id` FROM `ProductLabel` WHERE `id` = @mock_published_label_id LIMIT 1);

INSERT INTO `Document` (`creationTimestamp`, `storageKey`, `type`, `name`, `contentType`, `size`)
SELECT @mock_now, 'mock-logo-serra-azul-2026', 'IMAGE', 'mock-logo-serra-azul.png', 'image/png', 68
WHERE NOT EXISTS (SELECT 1 FROM `Document` WHERE `storageKey` = 'mock-logo-serra-azul-2026');
SET @mock_logo_document_id := (SELECT `id` FROM `Document` WHERE `storageKey` = 'mock-logo-serra-azul-2026' LIMIT 1);

INSERT INTO `Document` (`creationTimestamp`, `storageKey`, `type`, `name`, `contentType`, `size`)
SELECT @mock_now, 'mock-quality-report-serra-azul-2026', 'GENERAL', 'mock-quality-report.txt', 'text/plain', 126
WHERE NOT EXISTS (SELECT 1 FROM `Document` WHERE `storageKey` = 'mock-quality-report-serra-azul-2026');
SET @mock_quality_document_id := (SELECT `id` FROM `Document` WHERE `storageKey` = 'mock-quality-report-serra-azul-2026' LIMIT 1);

UPDATE `Company` SET `logo_id` = @mock_logo_document_id WHERE `id` = @mock_company_id;
UPDATE `Product` SET `photo_id` = @mock_logo_document_id WHERE `id` = @mock_product_id;
UPDATE `ProductLabelContent` SET `photo_id` = @mock_logo_document_id WHERE `id` = @mock_published_content_id;

INSERT INTO `CompanyDocument` (`category`, `description`, `name`, `type`, `company_id`, `document_id`)
SELECT 'PRODUCTION_RECORD', 'Mock quality-control report used for file-download checks.', 'Mock quality report', 'FILE', @mock_company_id, @mock_quality_document_id
WHERE NOT EXISTS (SELECT 1 FROM `CompanyDocument` WHERE `company_id` = @mock_company_id AND `document_id` = @mock_quality_document_id);
SET @mock_company_document_id := (SELECT `id` FROM `CompanyDocument` WHERE `company_id` = @mock_company_id AND `document_id` = @mock_quality_document_id LIMIT 1);

INSERT INTO `ProductLabelCompanyDocument` (`productLabelId`, `companyDocumentId`)
SELECT @mock_published_label_id, @mock_company_document_id
WHERE NOT EXISTS (SELECT 1 FROM `ProductLabelCompanyDocument` WHERE `productLabelId` = @mock_published_label_id AND `companyDocumentId` = @mock_company_document_id);

-- The draft has separate mutable content, but reuses the stable product copy
-- components from the published label because it is intentionally never shown
-- outside administrative screens.
INSERT INTO `ProductLabelContent` (`entityVersion`, `name`, `description`, `originText`, `photo_id`, `company_id`, `process_id`, `responsibility_id`, `sustainability_id`, `journey_id`, `settings_id`, `businessToCustomerSettings_id`)
SELECT 0, 'Café Serra Azul Draft Mock', 'Unpublished label used to verify the public publication gate.', 'Private mock origin.', @mock_logo_document_id,
       `company_id`, `process_id`, `responsibility_id`, `sustainability_id`, `journey_id`, `settings_id`, `businessToCustomerSettings_id`
FROM `ProductLabelContent`
WHERE `id` = @mock_published_content_id
  AND NOT EXISTS (SELECT 1 FROM `ProductLabelContent` WHERE `company_id` = @mock_company_id AND `name` = 'Café Serra Azul Draft Mock');
SET @mock_draft_content_id := (SELECT `id` FROM `ProductLabelContent` WHERE `company_id` = @mock_company_id AND `name` = 'Café Serra Azul Draft Mock' LIMIT 1);

INSERT INTO `ProductLabel` (`entityVersion`, `product_id`, `content_id`, `status`, `uuid`, `title`, `language`)
SELECT 0, @mock_product_id, @mock_draft_content_id, 'UNPUBLISHED', 'mockcafeserraazuldraft2026', 'Draft mock label — not public', 'EN'
WHERE NOT EXISTS (SELECT 1 FROM `ProductLabel` WHERE `uuid` = 'mockcafeserraazuldraft2026');
SET @mock_draft_label_id := (SELECT `id` FROM `ProductLabel` WHERE `uuid` = 'mockcafeserraazuldraft2026' LIMIT 1);

INSERT INTO `ProductLabelBatch` (`entityVersion`, `label_id`, `number`, `productionDate`, `expiryDate`, `checkAuthenticity`, `traceOrigin`)
SELECT 0, @mock_draft_label_id, 'MOCK-DRAFT-BATCH-2026-001', '2026-09-01', '2027-09-01', TRUE, TRUE
WHERE NOT EXISTS (SELECT 1 FROM `ProductLabelBatch` WHERE `label_id` = @mock_draft_label_id AND `number` = 'MOCK-DRAFT-BATCH-2026-001');

INSERT INTO `ProductLabelFeedback` (`creationTimestamp`, `updateTimestamp`, `email`, `feedback`, `gdprConsent`, `privacyPolicyConsent`, `termsOfUseConsent`, `type`, `label_id`)
SELECT @mock_now, @mock_now, 'shopper@mock.inatrace.local', 'The mock traceability information is clear and useful.', TRUE, TRUE, TRUE, 'PRAISE', @mock_published_label_id
WHERE NOT EXISTS (SELECT 1 FROM `ProductLabelFeedback` WHERE `label_id` = @mock_published_label_id AND `email` = 'shopper@mock.inatrace.local');

COMMIT;

SELECT
  @mock_published_label_id AS published_label_id,
  @mock_draft_label_id AS draft_label_id,
  @mock_logo_document_id AS logo_document_id,
  @mock_quality_document_id AS quality_document_id;
