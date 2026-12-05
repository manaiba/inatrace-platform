-- INATrace processing and supply-chain mock data
--
-- Run MOCKUP_INATRACE.sql first, in the same database. This scenario is
-- idempotent and adds the facilities, actions, evidence fields and historic
-- stock movements needed to exercise processing-order, stock, payment and
-- product-order screens with the mock admin account.
--
-- Do not load in production.

SET NAMES utf8mb4;
SET time_zone = '+00:00';
SET @mock_now = UTC_TIMESTAMP(6);

START TRANSACTION;

SET @mock_company_id := (SELECT `id` FROM `Company` WHERE `name` = 'Mock INATrace Café' LIMIT 1);
SET @mock_admin_id := (SELECT `id` FROM `User` WHERE `email` = 'mock.admin@inatrace.local' LIMIT 1);
SET @mock_value_chain_id := (SELECT `id` FROM `ValueChain` WHERE `name` = 'Cadeia de Café Mock' LIMIT 1);
SET @mock_measure_unit_id := (SELECT `id` FROM `MeasureUnitType` WHERE `code` = 'MOCK_KG' LIMIT 1);
SET @mock_product_id := (SELECT `id` FROM `Product` WHERE `company_id` = @mock_company_id AND `name` = 'Café Serra Azul Mock' LIMIT 1);
SET @mock_raw_semi_product_id := (SELECT `id` FROM `SemiProduct` WHERE `name` = 'Café verde especial mock' LIMIT 1);
SET @mock_final_product_id := (SELECT `id` FROM `FinalProduct` WHERE `product_id` = @mock_product_id AND `name` = 'Café torrado Serra Azul Mock' LIMIT 1);
SET @mock_farmer_id := (SELECT `id` FROM `UserCustomer` WHERE `company_id` = @mock_company_id AND `farmerCompanyInternalId` = 'MOCK-FARMER-001' LIMIT 1);
SET @mock_customer_id := (SELECT `id` FROM `CompanyCustomer` WHERE `company_id` = @mock_company_id AND `vatId` = 'MOCK-CNPJ-001' LIMIT 1);
SET @mock_collection_facility_id := (SELECT `id` FROM `Facility` WHERE `company_id` = @mock_company_id AND `name` = 'Unidade Serra Azul Mock' LIMIT 1);
SET @mock_purchase_stock_order_id := (SELECT `id` FROM `StockOrder` WHERE `company_id` = @mock_company_id AND `identifier` = 'MOCK-PO-2026-001' LIMIT 1);

-- Processing product, facility types and facilities.
INSERT INTO `SemiProduct` (`creationTimestamp`, `updateTimestamp`, `name`, `description`, `measurementUnitType_id`, `isSKU`, `isBuyable`, `isSKUEndCustomer`)
SELECT @mock_now, @mock_now, 'Café seco mock', 'Café verde após a secagem de demonstração.', @mock_measure_unit_id, TRUE, TRUE, FALSE
WHERE NOT EXISTS (SELECT 1 FROM `SemiProduct` WHERE `name` = 'Café seco mock');
SET @mock_dried_semi_product_id := (SELECT `id` FROM `SemiProduct` WHERE `name` = 'Café seco mock' LIMIT 1);

INSERT INTO `SemiProductTranslation` (`entityVersion`, `language`, `name`, `description`, `semiProduct_id`)
SELECT 0, 'EN', 'Mock dried green coffee', 'Green coffee after the mock drying step.', @mock_dried_semi_product_id
WHERE NOT EXISTS (SELECT 1 FROM `SemiProductTranslation` WHERE `semiProduct_id` = @mock_dried_semi_product_id AND `language` = 'EN');

INSERT INTO `ValueChainSemiProduct` (`valueChain_id`, `semiProduct_id`)
SELECT @mock_value_chain_id, @mock_dried_semi_product_id
WHERE NOT EXISTS (SELECT 1 FROM `ValueChainSemiProduct` WHERE `valueChain_id` = @mock_value_chain_id AND `semiProduct_id` = @mock_dried_semi_product_id);

INSERT INTO `FacilityType` (`code`, `label`)
SELECT 'MOCK_DRYING_YARD', 'Mock drying yard'
WHERE NOT EXISTS (SELECT 1 FROM `FacilityType` WHERE `code` = 'MOCK_DRYING_YARD');
INSERT INTO `FacilityType` (`code`, `label`)
SELECT 'MOCK_WAREHOUSE', 'Mock warehouse'
WHERE NOT EXISTS (SELECT 1 FROM `FacilityType` WHERE `code` = 'MOCK_WAREHOUSE');
UPDATE `FacilityType`
SET `label` = CASE `code`
  WHEN 'MOCK_DRYING_YARD' THEN 'Mock drying yard'
  WHEN 'MOCK_WAREHOUSE' THEN 'Mock warehouse'
END
WHERE `code` IN ('MOCK_DRYING_YARD', 'MOCK_WAREHOUSE');
SET @mock_drying_type_id := (SELECT `id` FROM `FacilityType` WHERE `code` = 'MOCK_DRYING_YARD' LIMIT 1);
SET @mock_warehouse_type_id := (SELECT `id` FROM `FacilityType` WHERE `code` = 'MOCK_WAREHOUSE' LIMIT 1);

INSERT INTO `ValueChainFacilityType` (`valueChain_id`, `facilityType_id`)
SELECT @mock_value_chain_id, @mock_drying_type_id
WHERE NOT EXISTS (SELECT 1 FROM `ValueChainFacilityType` WHERE `valueChain_id` = @mock_value_chain_id AND `facilityType_id` = @mock_drying_type_id);
INSERT INTO `ValueChainFacilityType` (`valueChain_id`, `facilityType_id`)
SELECT @mock_value_chain_id, @mock_warehouse_type_id
WHERE NOT EXISTS (SELECT 1 FROM `ValueChainFacilityType` WHERE `valueChain_id` = @mock_value_chain_id AND `facilityType_id` = @mock_warehouse_type_id);

INSERT INTO `FacilityLocation` (`entityVersion`, `address_address`, `address_city`, `address_state`, `address_zip`, `address_country_id`, `latitude`, `longitude`, `pinName`, `isPubliclyVisible`)
SELECT 0, 'Estrada do Café, 200', 'Serra Azul', 'Minas Gerais', '37500-000',
       (SELECT `id` FROM `Country` WHERE `code` = 'BR' LIMIT 1), -22.4250, -45.2200, 'Mock drying yard location', TRUE
WHERE NOT EXISTS (SELECT 1 FROM `FacilityLocation` WHERE `pinName` = 'Mock drying yard location');
SET @mock_drying_location_id := (SELECT `id` FROM `FacilityLocation` WHERE `pinName` = 'Mock drying yard location' LIMIT 1);

INSERT INTO `FacilityLocation` (`entityVersion`, `address_address`, `address_city`, `address_state`, `address_zip`, `address_country_id`, `latitude`, `longitude`, `pinName`, `isPubliclyVisible`)
SELECT 0, 'Avenida do Café, 300', 'Serra Azul', 'Minas Gerais', '37500-000',
       (SELECT `id` FROM `Country` WHERE `code` = 'BR' LIMIT 1), -22.4210, -45.2250, 'Mock warehouse location', TRUE
WHERE NOT EXISTS (SELECT 1 FROM `FacilityLocation` WHERE `pinName` = 'Mock warehouse location');
SET @mock_warehouse_location_id := (SELECT `id` FROM `FacilityLocation` WHERE `pinName` = 'Mock warehouse location' LIMIT 1);

INSERT INTO `Facility` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `name`, `isCollectionFacility`, `isPublic`, `isDeactivated`, `displayOrganic`, `displayTare`, `company_id`, `facilityType_id`, `facilityLocation_id`)
SELECT @mock_now, @mock_now, 0, 'Pátio de Secagem Mock', FALSE, TRUE, FALSE, TRUE, TRUE, @mock_company_id, @mock_drying_type_id, @mock_drying_location_id
WHERE NOT EXISTS (SELECT 1 FROM `Facility` WHERE `company_id` = @mock_company_id AND `name` = 'Pátio de Secagem Mock');
SET @mock_drying_facility_id := (SELECT `id` FROM `Facility` WHERE `company_id` = @mock_company_id AND `name` = 'Pátio de Secagem Mock' LIMIT 1);

INSERT INTO `Facility` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `name`, `isCollectionFacility`, `isPublic`, `isDeactivated`, `displayOrganic`, `displayTare`, `company_id`, `facilityType_id`, `facilityLocation_id`)
SELECT @mock_now, @mock_now, 0, 'Armazém Mock', FALSE, TRUE, FALSE, TRUE, TRUE, @mock_company_id, @mock_warehouse_type_id, @mock_warehouse_location_id
WHERE NOT EXISTS (SELECT 1 FROM `Facility` WHERE `company_id` = @mock_company_id AND `name` = 'Armazém Mock');
SET @mock_warehouse_facility_id := (SELECT `id` FROM `Facility` WHERE `company_id` = @mock_company_id AND `name` = 'Armazém Mock' LIMIT 1);

INSERT INTO `FacilityTranslation` (`entityVersion`, `language`, `name`, `facility_id`)
SELECT 0, 'EN', 'Mock drying yard', @mock_drying_facility_id
WHERE NOT EXISTS (SELECT 1 FROM `FacilityTranslation` WHERE `facility_id` = @mock_drying_facility_id AND `language` = 'EN');
INSERT INTO `FacilityTranslation` (`entityVersion`, `language`, `name`, `facility_id`)
SELECT 0, 'EN', 'Mock warehouse', @mock_warehouse_facility_id
WHERE NOT EXISTS (SELECT 1 FROM `FacilityTranslation` WHERE `facility_id` = @mock_warehouse_facility_id AND `language` = 'EN');

INSERT INTO `FacilityValueChain` (`facility_id`, `valueChain_id`)
SELECT @mock_drying_facility_id, @mock_value_chain_id
WHERE NOT EXISTS (SELECT 1 FROM `FacilityValueChain` WHERE `facility_id` = @mock_drying_facility_id AND `valueChain_id` = @mock_value_chain_id);
INSERT INTO `FacilityValueChain` (`facility_id`, `valueChain_id`)
SELECT @mock_warehouse_facility_id, @mock_value_chain_id
WHERE NOT EXISTS (SELECT 1 FROM `FacilityValueChain` WHERE `facility_id` = @mock_warehouse_facility_id AND `valueChain_id` = @mock_value_chain_id);

INSERT INTO `FacilitySemiProduct` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `facility_id`, `semiProduct_id`)
SELECT @mock_now, @mock_now, 0, @mock_drying_facility_id, @mock_raw_semi_product_id
WHERE NOT EXISTS (SELECT 1 FROM `FacilitySemiProduct` WHERE `facility_id` = @mock_drying_facility_id AND `semiProduct_id` = @mock_raw_semi_product_id);
INSERT INTO `FacilitySemiProduct` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `facility_id`, `semiProduct_id`)
SELECT @mock_now, @mock_now, 0, @mock_drying_facility_id, @mock_dried_semi_product_id
WHERE NOT EXISTS (SELECT 1 FROM `FacilitySemiProduct` WHERE `facility_id` = @mock_drying_facility_id AND `semiProduct_id` = @mock_dried_semi_product_id);
INSERT INTO `FacilitySemiProduct` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `facility_id`, `semiProduct_id`)
SELECT @mock_now, @mock_now, 0, @mock_warehouse_facility_id, @mock_dried_semi_product_id
WHERE NOT EXISTS (SELECT 1 FROM `FacilitySemiProduct` WHERE `facility_id` = @mock_warehouse_facility_id AND `semiProduct_id` = @mock_dried_semi_product_id);
INSERT INTO `FacilityFinalProduct` (`facility_id`, `finalProduct_id`)
SELECT @mock_warehouse_facility_id, @mock_final_product_id
WHERE NOT EXISTS (SELECT 1 FROM `FacilityFinalProduct` WHERE `facility_id` = @mock_warehouse_facility_id AND `finalProduct_id` = @mock_final_product_id);

-- Two actions make the processing page usable and exercise both semi-product
-- and final-product output paths.
INSERT INTO `ProcessingAction` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `sortOrder`, `prefix`, `estimatedOutputQuantityPerUnit`, `repackedOutputFinalProducts`, `type`, `company_id`, `inputSemiProduct_id`)
SELECT @mock_now, @mock_now, 0, 10, 'MOCK-DRY', 0.92, FALSE, 'PROCESSING', @mock_company_id, @mock_raw_semi_product_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingAction` WHERE `company_id` = @mock_company_id AND `prefix` = 'MOCK-DRY');
SET @mock_drying_action_id := (SELECT `id` FROM `ProcessingAction` WHERE `company_id` = @mock_company_id AND `prefix` = 'MOCK-DRY' LIMIT 1);

INSERT INTO `ProcessingAction` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `sortOrder`, `prefix`, `repackedOutputFinalProducts`, `type`, `company_id`, `inputSemiProduct_id`, `outputFinalProduct_id`)
SELECT @mock_now, @mock_now, 0, 20, 'MOCK-ROAST', FALSE, 'FINAL_PROCESSING', @mock_company_id, @mock_dried_semi_product_id, @mock_final_product_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingAction` WHERE `company_id` = @mock_company_id AND `prefix` = 'MOCK-ROAST');
SET @mock_roasting_action_id := (SELECT `id` FROM `ProcessingAction` WHERE `company_id` = @mock_company_id AND `prefix` = 'MOCK-ROAST' LIMIT 1);

INSERT INTO `ProcessingActionTranslation` (`entityVersion`, `language`, `name`, `description`, `processingAction_id`)
SELECT 0, 'EN', 'Mock drying', 'Dry raw mock coffee into dried green coffee.', @mock_drying_action_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingActionTranslation` WHERE `processingAction_id` = @mock_drying_action_id AND `language` = 'EN');
INSERT INTO `ProcessingActionTranslation` (`entityVersion`, `language`, `name`, `description`, `processingAction_id`)
SELECT 0, 'EN', 'Mock roasting', 'Produce the final mock coffee product.', @mock_roasting_action_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingActionTranslation` WHERE `processingAction_id` = @mock_roasting_action_id AND `language` = 'EN');

INSERT INTO `ProcessingActionValueChain` (`processingAction_id`, `valueChain_id`)
SELECT @mock_drying_action_id, @mock_value_chain_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingActionValueChain` WHERE `processingAction_id` = @mock_drying_action_id AND `valueChain_id` = @mock_value_chain_id);
INSERT INTO `ProcessingActionValueChain` (`processingAction_id`, `valueChain_id`)
SELECT @mock_roasting_action_id, @mock_value_chain_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingActionValueChain` WHERE `processingAction_id` = @mock_roasting_action_id AND `valueChain_id` = @mock_value_chain_id);
-- Supported facilities constrain the *input* location.  The available raw
-- purchase lot lives at the collection point; the drying yard is selected as
-- the output facility below because it supports the dried semi-product.
DELETE FROM `ProcessingActionFacility`
WHERE `facility_id` = @mock_drying_facility_id
  AND `processingAction_id` = @mock_drying_action_id;
INSERT INTO `ProcessingActionFacility` (`facility_id`, `processingAction_id`)
SELECT @mock_collection_facility_id, @mock_drying_action_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingActionFacility` WHERE `facility_id` = @mock_collection_facility_id AND `processingAction_id` = @mock_drying_action_id);
INSERT INTO `ProcessingActionFacility` (`facility_id`, `processingAction_id`)
SELECT @mock_warehouse_facility_id, @mock_roasting_action_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingActionFacility` WHERE `facility_id` = @mock_warehouse_facility_id AND `processingAction_id` = @mock_roasting_action_id);
INSERT INTO `ProcessingActionOutputSemiProduct` (`maxOutputWeight`, `repackedOutput`, `outputSemiProduct_id`, `processingAction_id`)
SELECT NULL, FALSE, @mock_dried_semi_product_id, @mock_drying_action_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingActionOutputSemiProduct` WHERE `processingAction_id` = @mock_drying_action_id AND `outputSemiProduct_id` = @mock_dried_semi_product_id);

-- This NUMBER field is deliberately mandatory. It is the manual regression
-- fixture for frontend issue #24 and must be rendered on the drying form.
INSERT INTO `ProcessingEvidenceField` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `fieldName`, `label`, `type`)
SELECT @mock_now, @mock_now, 0, 'MOCK_MOISTURE_CONTENT', 'Moisture content', 'NUMBER'
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingEvidenceField` WHERE `fieldName` = 'MOCK_MOISTURE_CONTENT');
SET @mock_moisture_field_id := (SELECT `id` FROM `ProcessingEvidenceField` WHERE `fieldName` = 'MOCK_MOISTURE_CONTENT' LIMIT 1);
INSERT INTO `ProcessingEvidenceFieldTranslation` (`entityVersion`, `language`, `label`, `processingEvidenceField_id`)
SELECT 0, 'EN', 'Moisture content', @mock_moisture_field_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingEvidenceFieldTranslation` WHERE `processingEvidenceField_id` = @mock_moisture_field_id AND `language` = 'EN');
INSERT INTO `ValueChainProcessingEvidenceField` (`processingEvidenceField_id`, `valueChain_id`)
SELECT @mock_moisture_field_id, @mock_value_chain_id
WHERE NOT EXISTS (SELECT 1 FROM `ValueChainProcessingEvidenceField` WHERE `processingEvidenceField_id` = @mock_moisture_field_id AND `valueChain_id` = @mock_value_chain_id);
INSERT INTO `ProcessingActionPEF` (`mandatory`, `requiredOnQuote`, `processingAction_id`, `processingEvidenceField_id`)
SELECT TRUE, FALSE, @mock_drying_action_id, @mock_moisture_field_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingActionPEF` WHERE `processingAction_id` = @mock_drying_action_id AND `processingEvidenceField_id` = @mock_moisture_field_id);

-- Historic raw -> dried -> final chain, plus a purchase payment and customer
-- order, gives dashboard, history, payment and product-order screens data.
UPDATE `StockOrder`
SET `fulfilledQuantity` = 600.000, `availableQuantity` = 600.000
WHERE `id` = @mock_purchase_stock_order_id AND `identifier` = 'MOCK-PO-2026-001';

INSERT INTO `ProcessingOrder` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `initiatorUserId`, `processingDate`, `processingAction_id`)
SELECT @mock_now, @mock_now, 0, @mock_admin_id, '2026-09-04', @mock_drying_action_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingOrder` WHERE `processingAction_id` = @mock_drying_action_id AND `processingDate` = '2026-09-04');
SET @mock_drying_order_id := (SELECT `id` FROM `ProcessingOrder` WHERE `processingAction_id` = @mock_drying_action_id AND `processingDate` = '2026-09-04' LIMIT 1);

INSERT INTO `StockOrder` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `createdBy_id`, `creatorId`, `identifier`, `semiProduct_id`, `facility_id`, `company_id`, `measurementUnitType_id`, `processingOrder_id`, `totalQuantity`, `fulfilledQuantity`, `availableQuantity`, `productionDate`, `currency`, `orderType`, `lotPrefix`, `internalLotNumber`, `isOpenOrder`, `isAvailable`, `organic`)
SELECT @mock_now, @mock_now, 0, @mock_admin_id, @mock_admin_id, 'MOCK-DRIED-2026-001', @mock_dried_semi_product_id, @mock_drying_facility_id, @mock_company_id, @mock_measure_unit_id, @mock_drying_order_id, 552.000, 0.000, 552.000, '2026-09-04', 'BRL', 'PROCESSING_ORDER', 'MOCK-DRY', '2026-001', FALSE, TRUE, TRUE
WHERE NOT EXISTS (SELECT 1 FROM `StockOrder` WHERE `company_id` = @mock_company_id AND `identifier` = 'MOCK-DRIED-2026-001');
SET @mock_dried_stock_order_id := (SELECT `id` FROM `StockOrder` WHERE `company_id` = @mock_company_id AND `identifier` = 'MOCK-DRIED-2026-001' LIMIT 1);

INSERT INTO `Transaction` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `company_id`, `initiationUserId`, `sourceStockOrder_id`, `semiProduct_id`, `sourceFacility_id`, `targetProcessingOrder_id`, `isProcessing`, `status`, `inputMeasureUnitType_id`, `inputQuantity`, `outputQuantity`, `currency`)
SELECT @mock_now, @mock_now, 0, @mock_company_id, @mock_admin_id, @mock_purchase_stock_order_id, @mock_raw_semi_product_id, @mock_collection_facility_id, @mock_drying_order_id, TRUE, 'EXECUTED', @mock_measure_unit_id, 600.000, 552.000, 'BRL'
WHERE NOT EXISTS (SELECT 1 FROM `Transaction` WHERE `sourceStockOrder_id` = @mock_purchase_stock_order_id AND `targetProcessingOrder_id` = @mock_drying_order_id);

INSERT INTO `ProcessingOrder` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `initiatorUserId`, `processingDate`, `processingAction_id`)
SELECT @mock_now, @mock_now, 0, @mock_admin_id, '2026-09-05', @mock_roasting_action_id
WHERE NOT EXISTS (SELECT 1 FROM `ProcessingOrder` WHERE `processingAction_id` = @mock_roasting_action_id AND `processingDate` = '2026-09-05');
SET @mock_roasting_order_id := (SELECT `id` FROM `ProcessingOrder` WHERE `processingAction_id` = @mock_roasting_action_id AND `processingDate` = '2026-09-05' LIMIT 1);

INSERT INTO `StockOrder` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `createdBy_id`, `creatorId`, `identifier`, `finalProduct_id`, `facility_id`, `company_id`, `measurementUnitType_id`, `processingOrder_id`, `totalQuantity`, `fulfilledQuantity`, `availableQuantity`, `productionDate`, `currency`, `orderType`, `lotPrefix`, `internalLotNumber`, `isOpenOrder`, `isAvailable`, `organic`)
SELECT @mock_now, @mock_now, 0, @mock_admin_id, @mock_admin_id, 'MOCK-FINAL-2026-001', @mock_final_product_id, @mock_warehouse_facility_id, @mock_company_id, @mock_measure_unit_id, @mock_roasting_order_id, 530.000, 0.000, 530.000, '2026-09-05', 'BRL', 'PROCESSING_ORDER', 'MOCK-ROAST', '2026-001', FALSE, TRUE, TRUE
WHERE NOT EXISTS (SELECT 1 FROM `StockOrder` WHERE `company_id` = @mock_company_id AND `identifier` = 'MOCK-FINAL-2026-001');
SET @mock_final_stock_order_id := (SELECT `id` FROM `StockOrder` WHERE `company_id` = @mock_company_id AND `identifier` = 'MOCK-FINAL-2026-001' LIMIT 1);

INSERT INTO `Transaction` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `company_id`, `initiationUserId`, `sourceStockOrder_id`, `semiProduct_id`, `sourceFacility_id`, `targetProcessingOrder_id`, `isProcessing`, `status`, `inputMeasureUnitType_id`, `inputQuantity`, `outputQuantity`, `currency`)
SELECT @mock_now, @mock_now, 0, @mock_company_id, @mock_admin_id, @mock_dried_stock_order_id, @mock_dried_semi_product_id, @mock_drying_facility_id, @mock_roasting_order_id, TRUE, 'EXECUTED', @mock_measure_unit_id, 552.000, 530.000, 'BRL'
WHERE NOT EXISTS (SELECT 1 FROM `Transaction` WHERE `sourceStockOrder_id` = @mock_dried_stock_order_id AND `targetProcessingOrder_id` = @mock_roasting_order_id);

INSERT INTO `ProductOrder` (`creationTimestamp`, `updateTimestamp`, `deliveryDeadline`, `orderId`, `requiredOrganic`, `requiredWomensOnly`, `customer_id`, `facility_id`)
SELECT @mock_now, @mock_now, '2026-10-15', 'MOCK-SALES-2026-001', TRUE, FALSE, @mock_customer_id, @mock_warehouse_facility_id
WHERE NOT EXISTS (SELECT 1 FROM `ProductOrder` WHERE `orderId` = 'MOCK-SALES-2026-001');

INSERT INTO `BulkPayment` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `currency`, `formalCreationTime`, `paymentDescription`, `paymentPurposeType`, `receiptNumber`, `totalAmount`, `createdBy_id`, `payingCompany_id`)
SELECT @mock_now, @mock_now, 0, 'BRL', @mock_now, 'Mock farmer settlement for the first purchase.', 'INVOICE_PAYMENT', 'MOCK-BULK-2026-001', 6000.000, @mock_admin_id, @mock_company_id
WHERE NOT EXISTS (SELECT 1 FROM `BulkPayment` WHERE `receiptNumber` = 'MOCK-BULK-2026-001');
SET @mock_bulk_payment_id := (SELECT `id` FROM `BulkPayment` WHERE `receiptNumber` = 'MOCK-BULK-2026-001' LIMIT 1);

INSERT INTO `Payment` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `amount`, `currency`, `formalCreationTime`, `orderReference`, `paymentConfirmedAtTime`, `paymentPurposeType`, `paymentStatus`, `paymentType`, `preferredWayOfPayment`, `productionDate`, `purchased`, `receiptDocumentType`, `receiptNumber`, `recipientType`, `totalPaid`, `bulkPayment_id`, `createdBy_id`, `payingCompany_id`, `paymentConfirmedByCompany_id`, `paymentConfirmedByUser_id`, `recipientUserCustomer_id`, `stockOrder_id`)
SELECT @mock_now, @mock_now, 0, 6000.000, 'BRL', '2026-09-03', 'MOCK-PO-2026-001', @mock_now, 'INVOICE_PAYMENT', 'CONFIRMED', 'BANK_TRANSFER', 'BANK_TRANSFER', '2026-09-01', 1200.000, 'RECEIPT', 'MOCK-PAY-2026-001', 'USER_CUSTOMER', 6000.000, @mock_bulk_payment_id, @mock_admin_id, @mock_company_id, @mock_company_id, @mock_admin_id, @mock_farmer_id, @mock_purchase_stock_order_id
WHERE NOT EXISTS (SELECT 1 FROM `Payment` WHERE `receiptNumber` = 'MOCK-PAY-2026-001');

COMMIT;

SELECT
    @mock_drying_facility_id AS mock_drying_facility_id,
    @mock_warehouse_facility_id AS mock_warehouse_facility_id,
    @mock_drying_action_id AS mock_drying_action_id,
    @mock_roasting_action_id AS mock_roasting_action_id,
    @mock_moisture_field_id AS mock_moisture_field_id,
    @mock_final_stock_order_id AS mock_final_stock_order_id;
