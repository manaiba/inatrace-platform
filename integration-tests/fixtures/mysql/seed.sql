-- INATrace development mock data
--
-- Run after the application has created/migrated the schema:
--   docker exec -i <mysql-container> mysql -u<user> -p <database> < MOCKUP_INATRACE.sql
--
-- This file is intentionally non-destructive: it does not DELETE or TRUNCATE
-- existing data. It is idempotent for its own records, identified by the
-- `Mock INATrace` names, the mock e-mails, and the `MOCK-*` codes below.
--
-- Development credentials created by this file:
--   mock.admin@inatrace.local     / password
--   mock.operator@inatrace.local  / password
--
-- This is the foundation scenario. Run the companion scripts afterwards for
-- tenant-isolation, processing, public-label and file-storage scenarios.
--
-- Do not load this file in production. The password is deliberately simple
-- because these are local development users only.

SET NAMES utf8mb4;
SET time_zone = '+00:00';
SET @mock_now = UTC_TIMESTAMP(6);

START TRANSACTION;

-- ---------------------------------------------------------------------------
-- Users and tenant
-- ---------------------------------------------------------------------------

INSERT INTO `User` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `email`, `password`, `status`, `name`, `surname`, `language`, `role`)
VALUES (@mock_now, @mock_now, 0, 'mock.admin@inatrace.local', '$2a$10$eSbQki/.n5nuasIq307OoO0EJQ.ePMayg2pgEmR73dy6zlgoKWTY2', 'ACTIVE', 'Marina', 'Administrador', 'EN', 'USER')
ON DUPLICATE KEY UPDATE
    `password` = VALUES(`password`), `status` = 'ACTIVE', `name` = VALUES(`name`), `surname` = VALUES(`surname`), `language` = 'EN', `role` = 'USER', `updateTimestamp` = @mock_now;

INSERT INTO `User` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `email`, `password`, `status`, `name`, `surname`, `language`, `role`)
VALUES (@mock_now, @mock_now, 0, 'mock.operator@inatrace.local', '$2a$10$eSbQki/.n5nuasIq307OoO0EJQ.ePMayg2pgEmR73dy6zlgoKWTY2', 'ACTIVE', 'Otávio', 'Operador', 'EN', 'USER')
ON DUPLICATE KEY UPDATE
    `password` = VALUES(`password`), `status` = 'ACTIVE', `name` = VALUES(`name`), `surname` = VALUES(`surname`), `language` = 'EN', `role` = 'USER', `updateTimestamp` = @mock_now;

SET @mock_admin_id := (SELECT `id` FROM `User` WHERE `email` = 'mock.admin@inatrace.local' LIMIT 1);
SET @mock_operator_id := (SELECT `id` FROM `User` WHERE `email` = 'mock.operator@inatrace.local' LIMIT 1);

INSERT INTO `Country` (`code`, `name`, `latitude`, `longitude`)
SELECT 'BR', 'Brazil', -14.2350, -51.9253
WHERE NOT EXISTS (SELECT 1 FROM `Country` WHERE `code` = 'BR');

INSERT INTO `CurrencyType` (`code`, `label`, `enabled`)
SELECT 'BRL', 'Brazilian Real', TRUE
WHERE NOT EXISTS (SELECT 1 FROM `CurrencyType` WHERE `code` = 'BRL');
INSERT INTO `CurrencyType` (`code`, `label`, `enabled`)
SELECT 'EUR', 'Euro', TRUE
WHERE NOT EXISTS (SELECT 1 FROM `CurrencyType` WHERE `code` = 'EUR');
INSERT INTO `CurrencyType` (`code`, `label`, `enabled`)
SELECT 'NGN', 'Nigerian Naira', TRUE
WHERE NOT EXISTS (SELECT 1 FROM `CurrencyType` WHERE `code` = 'NGN');
UPDATE `CurrencyType`
SET `label` = CASE `code`
  WHEN 'BRL' THEN 'Brazilian Real'
  WHEN 'EUR' THEN 'Euro'
  WHEN 'NGN' THEN 'Nigerian Naira'
END,
`enabled` = TRUE
WHERE `code` IN ('BRL', 'EUR', 'NGN');
SET @mock_brl_currency_id := (SELECT `id` FROM `CurrencyType` WHERE `code` = 'BRL' LIMIT 1);

INSERT INTO `Company` (`entityVersion`, `status`, `name`, `abbreviation`, `about`, `manager`, `email`, `phone`, `webPage`, `headquarters_address`, `headquarters_city`, `headquarters_state`, `headquarters_zip`, `headquarters_country_id`, `currency_id`, `displayPrefferedWayOfPayment`, `purchaseProofDocumentMultipleFarmers`)
SELECT 0, 'ACTIVE', 'Mock INATrace Café', 'MOCK-CAFE',
       'Cooperativa fictícia para demonstrar a rastreabilidade do café, da origem ao lote final.',
       'Marina Administrador', 'contato@mock.inatrace.local', '+55 11 99999-0000', 'https://example.test/mock-inatrace',
       'Estrada do Café, 100', 'Serra Azul', 'Minas Gerais', '37500-000',
       (SELECT `id` FROM `Country` WHERE `code` = 'BR' LIMIT 1), @mock_brl_currency_id, TRUE, TRUE
WHERE NOT EXISTS (SELECT 1 FROM `Company` WHERE `name` = 'Mock INATrace Café');

SET @mock_company_id := (SELECT `id` FROM `Company` WHERE `name` = 'Mock INATrace Café' ORDER BY `id` LIMIT 1);

UPDATE `Company`
SET `currency_id` = @mock_brl_currency_id,
    `headquarters_address` = COALESCE(`headquarters_address`, 'Estrada do Café, 100'),
    `headquarters_city` = COALESCE(`headquarters_city`, 'Serra Azul'),
    `headquarters_state` = COALESCE(`headquarters_state`, 'Minas Gerais'),
    `headquarters_zip` = COALESCE(`headquarters_zip`, '37500-000'),
    `headquarters_country_id` = COALESCE(`headquarters_country_id`, (SELECT `id` FROM `Country` WHERE `code` = 'BR' LIMIT 1))
WHERE `id` = @mock_company_id;

INSERT INTO `CompanyUser` (`entityVersion`, `role`, `user_id`, `company_id`)
SELECT 0, 'COMPANY_ADMIN', @mock_admin_id, @mock_company_id
WHERE NOT EXISTS (SELECT 1 FROM `CompanyUser` WHERE `user_id` = @mock_admin_id AND `company_id` = @mock_company_id);

INSERT INTO `CompanyUser` (`entityVersion`, `role`, `user_id`, `company_id`)
SELECT 0, 'COMPANY_USER', @mock_operator_id, @mock_company_id
WHERE NOT EXISTS (SELECT 1 FROM `CompanyUser` WHERE `user_id` = @mock_operator_id AND `company_id` = @mock_company_id);

-- ---------------------------------------------------------------------------
-- Catalogues and chain of value used by the tenant
-- ---------------------------------------------------------------------------

INSERT INTO `MeasureUnitType` (`code`, `label`, `weight`)
SELECT 'MOCK_KG', 'Quilograma mock', 1.000
WHERE NOT EXISTS (SELECT 1 FROM `MeasureUnitType` WHERE `code` = 'MOCK_KG');
SET @mock_measure_unit_id := (SELECT `id` FROM `MeasureUnitType` WHERE `code` = 'MOCK_KG' ORDER BY `id` LIMIT 1);

INSERT INTO `FacilityType` (`code`, `label`)
SELECT 'MOCK_WASHING_STATION', 'Estação de lavagem mock'
WHERE NOT EXISTS (SELECT 1 FROM `FacilityType` WHERE `code` = 'MOCK_WASHING_STATION');
SET @mock_facility_type_id := (SELECT `id` FROM `FacilityType` WHERE `code` = 'MOCK_WASHING_STATION' ORDER BY `id` LIMIT 1);

INSERT INTO `ProductType` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `code`, `name`, `description`)
SELECT @mock_now, @mock_now, 0, 'MOCK_COFFEE', 'Café mock', 'Tipo de produto usado exclusivamente pelos dados de demonstração.'
WHERE NOT EXISTS (SELECT 1 FROM `ProductType` WHERE `code` = 'MOCK_COFFEE');
SET @mock_product_type_id := (SELECT `id` FROM `ProductType` WHERE `code` = 'MOCK_COFFEE' ORDER BY `id` LIMIT 1);

INSERT INTO `ProductTypeTranslation` (`entityVersion`, `language`, `name`, `description`, `productType_id`)
SELECT 0, 'EN', 'Mock coffee', 'Product type used exclusively by the mock data.', @mock_product_type_id
WHERE NOT EXISTS (SELECT 1 FROM `ProductTypeTranslation` WHERE `productType_id` = @mock_product_type_id AND `language` = 'EN');

INSERT INTO `ValueChain` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `name`, `description`, `valueChainStatus`, `createdBy_id`, `productType_id`)
SELECT @mock_now, @mock_now, 0, 'Cadeia de Café Mock',
       'Cadeia de valor de exemplo: produtor, beneficiamento, lote e produto final.',
       'ENABLED', @mock_admin_id, @mock_product_type_id
WHERE NOT EXISTS (SELECT 1 FROM `ValueChain` WHERE `name` = 'Cadeia de Café Mock');
SET @mock_value_chain_id := (SELECT `id` FROM `ValueChain` WHERE `name` = 'Cadeia de Café Mock' ORDER BY `id` LIMIT 1);

INSERT INTO `CompanyValueChain` (`company_id`, `valueChain_id`)
SELECT @mock_company_id, @mock_value_chain_id
WHERE NOT EXISTS (SELECT 1 FROM `CompanyValueChain` WHERE `company_id` = @mock_company_id AND `valueChain_id` = @mock_value_chain_id);

INSERT INTO `ValueChainFacilityType` (`valueChain_id`, `facilityType_id`)
SELECT @mock_value_chain_id, @mock_facility_type_id
WHERE NOT EXISTS (SELECT 1 FROM `ValueChainFacilityType` WHERE `valueChain_id` = @mock_value_chain_id AND `facilityType_id` = @mock_facility_type_id);

INSERT INTO `ValueChainMeasureUnitType` (`valueChain_id`, `measureUnitType_id`)
SELECT @mock_value_chain_id, @mock_measure_unit_id
WHERE NOT EXISTS (SELECT 1 FROM `ValueChainMeasureUnitType` WHERE `valueChain_id` = @mock_value_chain_id AND `measureUnitType_id` = @mock_measure_unit_id);

INSERT INTO `SemiProduct` (`creationTimestamp`, `updateTimestamp`, `name`, `description`, `measurementUnitType_id`, `isSKU`, `isBuyable`, `isSKUEndCustomer`)
SELECT @mock_now, @mock_now, 'Café verde especial mock', 'Grãos de café verde, lote de demonstração.', @mock_measure_unit_id, TRUE, TRUE, FALSE
WHERE NOT EXISTS (SELECT 1 FROM `SemiProduct` WHERE `name` = 'Café verde especial mock');
SET @mock_semi_product_id := (SELECT `id` FROM `SemiProduct` WHERE `name` = 'Café verde especial mock' ORDER BY `id` LIMIT 1);

INSERT INTO `SemiProductTranslation` (`entityVersion`, `language`, `name`, `description`, `semiProduct_id`)
SELECT 0, 'EN', 'Mock specialty green coffee', 'Green coffee beans used by the mock traceability flow.', @mock_semi_product_id
WHERE NOT EXISTS (SELECT 1 FROM `SemiProductTranslation` WHERE `semiProduct_id` = @mock_semi_product_id AND `language` = 'EN');

INSERT INTO `ValueChainSemiProduct` (`valueChain_id`, `semiProduct_id`)
SELECT @mock_value_chain_id, @mock_semi_product_id
WHERE NOT EXISTS (SELECT 1 FROM `ValueChainSemiProduct` WHERE `valueChain_id` = @mock_value_chain_id AND `semiProduct_id` = @mock_semi_product_id);

-- ---------------------------------------------------------------------------
-- Product, label, producer, customer and facilities
-- ---------------------------------------------------------------------------

INSERT INTO `Process` (`production`)
SELECT 'Colheita seletiva, lavagem, secagem lenta e classificação por qualidade.'
WHERE NOT EXISTS (SELECT 1 FROM `Process` WHERE `production` = 'Colheita seletiva, lavagem, secagem lenta e classificação por qualidade.');
SET @mock_process_id := (SELECT `id` FROM `Process` WHERE `production` = 'Colheita seletiva, lavagem, secagem lenta e classificação por qualidade.' ORDER BY `id` LIMIT 1);

INSERT INTO `Responsibility` (`laborPolicies`)
SELECT 'Trabalho formal, valorização das produtoras e política de não utilização de trabalho infantil.'
WHERE NOT EXISTS (SELECT 1 FROM `Responsibility` WHERE `laborPolicies` = 'Trabalho formal, valorização das produtoras e política de não utilização de trabalho infantil.');
SET @mock_responsibility_id := (SELECT `id` FROM `Responsibility` WHERE `laborPolicies` = 'Trabalho formal, valorização das produtoras e política de não utilização de trabalho infantil.' ORDER BY `id` LIMIT 1);

INSERT INTO `Sustainability` (`production`, `packaging`, `co2Footprint`)
SELECT 'Uso racional de água e compostagem da polpa.', 'Embalagem reciclável e reutilizável.', '0.42 tCO2e por tonelada'
WHERE NOT EXISTS (SELECT 1 FROM `Sustainability` WHERE `co2Footprint` = '0.42 tCO2e por tonelada');
SET @mock_sustainability_id := (SELECT `id` FROM `Sustainability` WHERE `co2Footprint` = '0.42 tCO2e por tonelada' ORDER BY `id` LIMIT 1);

INSERT INTO `ProductJourney` (`markers`)
SELECT '-45.2730,-22.4050;-45.2150,-22.4300'
WHERE NOT EXISTS (SELECT 1 FROM `ProductJourney` WHERE `markers` = '-45.2730,-22.4050;-45.2150,-22.4300');
SET @mock_journey_id := (SELECT `id` FROM `ProductJourney` WHERE `markers` = '-45.2730,-22.4050;-45.2150,-22.4300' ORDER BY `id` LIMIT 1);

INSERT INTO `ProductSettings` (`costBreakdown`, `language`, `gdprText`, `privacyPolicyText`, `termsOfUseText`)
SELECT TRUE, 'EN', 'Dados mock para desenvolvimento.', 'Dados mock para desenvolvimento.', 'Dados mock para desenvolvimento.'
WHERE NOT EXISTS (SELECT 1 FROM `ProductSettings` WHERE `gdprText` = 'Dados mock para desenvolvimento.');
SET @mock_settings_id := (SELECT `id` FROM `ProductSettings` WHERE `gdprText` = 'Dados mock para desenvolvimento.' ORDER BY `id` LIMIT 1);

INSERT INTO `BusinessToCustomerSettings` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `primary_color`, `secondary_color`, `text_color`, `tab_fair_prices`, `tab_producers`, `tab_quality`, `tab_feedback`, `order_fair_prices`, `order_producers`, `order_quality`, `order_feedback`, `graphic_fair_prices`, `graphic_increase_of_income`, `graphic_quality`, `manual_farm_gate_price`, `manual_producer_price`, `container_size`)
SELECT @mock_now, @mock_now, 0, '#4B2E1E', '#D9A441', '#1F1F1F', TRUE, TRUE, TRUE, TRUE, 1, 2, 3, 4, TRUE, TRUE, TRUE, 12.50, 10.00, 60.00
WHERE NOT EXISTS (SELECT 1 FROM `BusinessToCustomerSettings` WHERE `primary_color` = '#4B2E1E' AND `secondary_color` = '#D9A441' AND `container_size` = 60.00);
SET @mock_b2c_id := (SELECT `id` FROM `BusinessToCustomerSettings` WHERE `primary_color` = '#4B2E1E' AND `secondary_color` = '#D9A441' AND `container_size` = 60.00 ORDER BY `id` LIMIT 1);

INSERT INTO `Product` (`entityVersion`, `status`, `name`, `description`, `originText`, `company_id`, `valueChain_id`, `process_id`, `responsibility_id`, `sustainability_id`, `journey_id`, `settings_id`, `businessToCustomerSettings_id`)
SELECT 0, 'ACTIVE', 'Café Serra Azul Mock',
       'Café arábica de altitude com notas de chocolate e frutas amarelas.',
       'Produtores familiares da Serra da Mantiqueira.',
       @mock_company_id, @mock_value_chain_id, @mock_process_id, @mock_responsibility_id, @mock_sustainability_id, @mock_journey_id, @mock_settings_id, @mock_b2c_id
WHERE NOT EXISTS (SELECT 1 FROM `Product` WHERE `company_id` = @mock_company_id AND `name` = 'Café Serra Azul Mock');
SET @mock_product_id := (SELECT `id` FROM `Product` WHERE `company_id` = @mock_company_id AND `name` = 'Café Serra Azul Mock' ORDER BY `id` LIMIT 1);

INSERT INTO `ProductCompany` (`product_id`, `company_id`, `type`)
SELECT @mock_product_id, @mock_company_id, 'OWNER'
WHERE NOT EXISTS (SELECT 1 FROM `ProductCompany` WHERE `product_id` = @mock_product_id AND `company_id` = @mock_company_id AND `type` = 'OWNER');

INSERT INTO `ProductLocation` (`entityVersion`, `latitude`, `longitude`, `numberOfFarmers`, `pinName`, `product_id`)
SELECT 0, -22.4050, -45.2730, 24, 'Origem Serra Azul', @mock_product_id
WHERE NOT EXISTS (SELECT 1 FROM `ProductLocation` WHERE `product_id` = @mock_product_id AND `pinName` = 'Origem Serra Azul');

INSERT INTO `UserCustomer` (`product_id`, `company_id`, `farmerCompanyInternalId`, `type`, `name`, `surname`, `phone`, `email`, `hasSmartphone`, `location`)
SELECT @mock_product_id, @mock_company_id, 'MOCK-FARMER-001', 'FARMER', 'Ana', 'Produtora', '+55 35 99999-1001', 'ana.produtora@mock.inatrace.local', TRUE, 'Serra Azul'
WHERE NOT EXISTS (SELECT 1 FROM `UserCustomer` WHERE `company_id` = @mock_company_id AND `farmerCompanyInternalId` = 'MOCK-FARMER-001');
SET @mock_farmer_id := (SELECT `id` FROM `UserCustomer` WHERE `company_id` = @mock_company_id AND `farmerCompanyInternalId` = 'MOCK-FARMER-001' ORDER BY `id` LIMIT 1);

INSERT INTO `Plot` (`plotName`, `geoId`, `lastUpdated`, `numberOfPlants`, `size`, `unit`, `crop_id`, `farmer_id`)
SELECT 'Mock Ana north plot', 'MOCK-PLOT-001', @mock_now, 900, 2.5, 'ha', @mock_product_type_id, @mock_farmer_id
WHERE NOT EXISTS (SELECT 1 FROM `Plot` WHERE `farmer_id` = @mock_farmer_id AND `geoId` = 'MOCK-PLOT-001');
SET @mock_plot_id := (SELECT `id` FROM `Plot` WHERE `farmer_id` = @mock_farmer_id AND `geoId` = 'MOCK-PLOT-001' LIMIT 1);

INSERT INTO `PlotCoordinate` (`latitude`, `longitude`, `plot_id`)
SELECT -22.4040, -45.2740, @mock_plot_id
WHERE NOT EXISTS (SELECT 1 FROM `PlotCoordinate` WHERE `plot_id` = @mock_plot_id AND `latitude` = -22.4040 AND `longitude` = -45.2740);

INSERT INTO `CompanyCustomer` (`product_id`, `company_id`, `name`, `officialCompanyName`, `vatId`, `contact`, `phone`, `email`)
SELECT @mock_product_id, @mock_company_id, 'Cafeteria Horizonte', 'Cafeteria Horizonte Ltda.', 'MOCK-CNPJ-001', 'Beatriz Compradora', '+55 11 99999-2001', 'compras@horizonte.mock'
WHERE NOT EXISTS (SELECT 1 FROM `CompanyCustomer` WHERE `company_id` = @mock_company_id AND `vatId` = 'MOCK-CNPJ-001');
SET @mock_customer_id := (SELECT `id` FROM `CompanyCustomer` WHERE `company_id` = @mock_company_id AND `vatId` = 'MOCK-CNPJ-001' ORDER BY `id` LIMIT 1);

INSERT INTO `FacilityLocation` (`entityVersion`, `address_address`, `address_city`, `address_state`, `address_zip`, `address_country_id`, `latitude`, `longitude`, `numberOfFarmers`, `pinName`, `isPubliclyVisible`)
SELECT 0, 'Estrada do Café, 100', 'Serra Azul', 'Minas Gerais', '37500-000', (SELECT `id` FROM `Country` WHERE `code` = 'BR' LIMIT 1), -22.4300, -45.2150, 24, 'Unidade de beneficiamento mock', TRUE
WHERE NOT EXISTS (SELECT 1 FROM `FacilityLocation` WHERE `pinName` = 'Unidade de beneficiamento mock');
SET @mock_facility_location_id := (SELECT `id` FROM `FacilityLocation` WHERE `pinName` = 'Unidade de beneficiamento mock' ORDER BY `id` LIMIT 1);

UPDATE `FacilityLocation`
SET `address_address` = 'Estrada do Café, 100', `address_city` = 'Serra Azul', `address_state` = 'Minas Gerais', `address_zip` = '37500-000', `address_country_id` = (SELECT `id` FROM `Country` WHERE `code` = 'BR' LIMIT 1)
WHERE `id` = @mock_facility_location_id AND (`address_address` IS NULL OR `address_country_id` IS NULL);

INSERT INTO `Facility` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `name`, `isCollectionFacility`, `isPublic`, `isDeactivated`, `displayOrganic`, `displayTare`, `company_id`, `facilityType_id`, `facilityLocation_id`)
SELECT @mock_now, @mock_now, 0, 'Unidade Serra Azul Mock', TRUE, TRUE, FALSE, TRUE, TRUE, @mock_company_id, @mock_facility_type_id, @mock_facility_location_id
WHERE NOT EXISTS (SELECT 1 FROM `Facility` WHERE `company_id` = @mock_company_id AND `name` = 'Unidade Serra Azul Mock');
SET @mock_facility_id := (SELECT `id` FROM `Facility` WHERE `company_id` = @mock_company_id AND `name` = 'Unidade Serra Azul Mock' ORDER BY `id` LIMIT 1);

INSERT INTO `FacilityTranslation` (`entityVersion`, `language`, `name`, `facility_id`)
SELECT 0, 'EN', 'Mock Serra Azul collection facility', @mock_facility_id
WHERE NOT EXISTS (SELECT 1 FROM `FacilityTranslation` WHERE `facility_id` = @mock_facility_id AND `language` = 'EN');

INSERT INTO `FacilityValueChain` (`facility_id`, `valueChain_id`)
SELECT @mock_facility_id, @mock_value_chain_id
WHERE NOT EXISTS (SELECT 1 FROM `FacilityValueChain` WHERE `facility_id` = @mock_facility_id AND `valueChain_id` = @mock_value_chain_id);

INSERT INTO `FacilitySemiProduct` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `facility_id`, `semiProduct_id`)
SELECT @mock_now, @mock_now, 0, @mock_facility_id, @mock_semi_product_id
WHERE NOT EXISTS (SELECT 1 FROM `FacilitySemiProduct` WHERE `facility_id` = @mock_facility_id AND `semiProduct_id` = @mock_semi_product_id);

-- The label intentionally receives its own mutable content records. This keeps
-- the normal UI mock compatible with both the old and the new DB constraints.
INSERT INTO `Process` (`production`)
SELECT 'Conteúdo copiado para a etiqueta mock.'
WHERE NOT EXISTS (SELECT 1 FROM `Process` WHERE `production` = 'Conteúdo copiado para a etiqueta mock.');
SET @mock_label_process_id := (SELECT `id` FROM `Process` WHERE `production` = 'Conteúdo copiado para a etiqueta mock.' ORDER BY `id` LIMIT 1);

INSERT INTO `Responsibility` (`laborPolicies`)
SELECT 'Conteúdo social da etiqueta mock.'
WHERE NOT EXISTS (SELECT 1 FROM `Responsibility` WHERE `laborPolicies` = 'Conteúdo social da etiqueta mock.');
SET @mock_label_responsibility_id := (SELECT `id` FROM `Responsibility` WHERE `laborPolicies` = 'Conteúdo social da etiqueta mock.' ORDER BY `id` LIMIT 1);

INSERT INTO `Sustainability` (`production`, `packaging`, `co2Footprint`)
SELECT 'Conteúdo ambiental da etiqueta mock.', 'Embalagem mock.', 'Mock label CO2'
WHERE NOT EXISTS (SELECT 1 FROM `Sustainability` WHERE `co2Footprint` = 'Mock label CO2');
SET @mock_label_sustainability_id := (SELECT `id` FROM `Sustainability` WHERE `co2Footprint` = 'Mock label CO2' ORDER BY `id` LIMIT 1);

INSERT INTO `ProductJourney` (`markers`)
SELECT '-45.2730,-22.4050'
WHERE NOT EXISTS (SELECT 1 FROM `ProductJourney` WHERE `markers` = '-45.2730,-22.4050');
SET @mock_label_journey_id := (SELECT `id` FROM `ProductJourney` WHERE `markers` = '-45.2730,-22.4050' ORDER BY `id` LIMIT 1);

INSERT INTO `ProductSettings` (`costBreakdown`, `language`, `gdprText`, `privacyPolicyText`, `termsOfUseText`)
SELECT FALSE, 'EN', 'Dados mock da etiqueta.', 'Dados mock da etiqueta.', 'Dados mock da etiqueta.'
WHERE NOT EXISTS (SELECT 1 FROM `ProductSettings` WHERE `gdprText` = 'Dados mock da etiqueta.');
SET @mock_label_settings_id := (SELECT `id` FROM `ProductSettings` WHERE `gdprText` = 'Dados mock da etiqueta.' ORDER BY `id` LIMIT 1);

INSERT INTO `BusinessToCustomerSettings` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `primary_color`, `secondary_color`, `text_color`, `tab_fair_prices`, `tab_producers`, `tab_quality`, `tab_feedback`)
SELECT @mock_now, @mock_now, 0, '#3D2618', '#C9952D', '#FFFFFF', TRUE, TRUE, TRUE, TRUE
WHERE NOT EXISTS (SELECT 1 FROM `BusinessToCustomerSettings` WHERE `primary_color` = '#3D2618' AND `secondary_color` = '#C9952D');
SET @mock_label_b2c_id := (SELECT `id` FROM `BusinessToCustomerSettings` WHERE `primary_color` = '#3D2618' AND `secondary_color` = '#C9952D' ORDER BY `id` LIMIT 1);

INSERT INTO `ProductLabelContent` (`entityVersion`, `name`, `description`, `originText`, `company_id`, `process_id`, `responsibility_id`, `sustainability_id`, `journey_id`, `settings_id`, `businessToCustomerSettings_id`)
SELECT 0, 'Café Serra Azul Mock', 'Etiqueta pública para demonstrar o produto e sua origem.', 'Serra da Mantiqueira.', @mock_company_id, @mock_label_process_id, @mock_label_responsibility_id, @mock_label_sustainability_id, @mock_label_journey_id, @mock_label_settings_id, @mock_label_b2c_id
WHERE NOT EXISTS (SELECT 1 FROM `ProductLabelContent` WHERE `company_id` = @mock_company_id AND `name` = 'Café Serra Azul Mock' AND `description` = 'Etiqueta pública para demonstrar o produto e sua origem.');
SET @mock_label_content_id := (SELECT `id` FROM `ProductLabelContent` WHERE `company_id` = @mock_company_id AND `name` = 'Café Serra Azul Mock' AND `description` = 'Etiqueta pública para demonstrar o produto e sua origem.' ORDER BY `id` LIMIT 1);

INSERT INTO `ProductLabel` (`entityVersion`, `product_id`, `content_id`, `status`, `uuid`, `title`, `language`)
SELECT 0, @mock_product_id, @mock_label_content_id, 'PUBLISHED', 'mockcafeserraazul2026', 'Café Serra Azul — Lote de demonstração', 'EN'
WHERE NOT EXISTS (SELECT 1 FROM `ProductLabel` WHERE `uuid` = 'mockcafeserraazul2026');
SET @mock_label_id := (SELECT `id` FROM `ProductLabel` WHERE `uuid` = 'mockcafeserraazul2026' LIMIT 1);

INSERT INTO `ProductLabelBatch` (`entityVersion`, `label_id`, `number`, `productionDate`, `expiryDate`, `checkAuthenticity`, `traceOrigin`)
SELECT 0, @mock_label_id, 'MOCK-BATCH-2026-001', '2026-09-01', '2027-09-01', TRUE, TRUE
WHERE NOT EXISTS (SELECT 1 FROM `ProductLabelBatch` WHERE `label_id` = @mock_label_id AND `number` = 'MOCK-BATCH-2026-001');

INSERT INTO `FinalProduct` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `name`, `description`, `measurementUnitType_id`, `product_id`)
SELECT @mock_now, @mock_now, 0, 'Café torrado Serra Azul Mock', 'Produto final de demonstração.', @mock_measure_unit_id, @mock_product_id
WHERE NOT EXISTS (SELECT 1 FROM `FinalProduct` WHERE `product_id` = @mock_product_id AND `name` = 'Café torrado Serra Azul Mock');
SET @mock_final_product_id := (SELECT `id` FROM `FinalProduct` WHERE `product_id` = @mock_product_id AND `name` = 'Café torrado Serra Azul Mock' ORDER BY `id` LIMIT 1);

INSERT INTO `FacilityFinalProduct` (`facility_id`, `finalProduct_id`)
SELECT @mock_facility_id, @mock_final_product_id
WHERE NOT EXISTS (SELECT 1 FROM `FacilityFinalProduct` WHERE `facility_id` = @mock_facility_id AND `finalProduct_id` = @mock_final_product_id);

INSERT INTO `FinalProductLabel` (`finalProduct_id`, `productLabel_id`)
SELECT @mock_final_product_id, @mock_label_id
WHERE NOT EXISTS (SELECT 1 FROM `FinalProductLabel` WHERE `finalProduct_id` = @mock_final_product_id AND `productLabel_id` = @mock_label_id);

-- ---------------------------------------------------------------------------
-- Traceability data: a purchase order and a stock transaction
-- ---------------------------------------------------------------------------

INSERT INTO `StockOrder` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `createdBy_id`, `creatorId`, `identifier`, `producerUserCustomer_id`, `consumerCompanyCustomer_id`, `semiProduct_id`, `facility_id`, `quoteFacility_id`, `quoteCompany_id`, `company_id`, `measurementUnitType_id`, `totalQuantity`, `totalGrossQuantity`, `fulfilledQuantity`, `availableQuantity`, `productionDate`, `deliveryTime`, `pricePerUnit`, `currency`, `isPurchaseOrder`, `orderType`, `lotPrefix`, `internalLotNumber`, `comments`, `organic`, `cost`, `paid`, `balance`, `preferredWayOfPayment`, `isOpenOrder`, `isAvailable`, `qrCodeTag`)
SELECT @mock_now, @mock_now, 0, @mock_admin_id, @mock_admin_id, 'MOCK-PO-2026-001', @mock_farmer_id, @mock_customer_id, @mock_semi_product_id, @mock_facility_id, @mock_facility_id, @mock_company_id, @mock_company_id, @mock_measure_unit_id, 1200.000, 1240.000, 0.000, 1200.000, '2026-09-01', '2026-09-03', 10.00, 'BRL', TRUE, 'PURCHASE_ORDER', 'MOCK', '2026-001', 'Lote criado para demonstrar a rastreabilidade.', TRUE, 12000.00, 6000.00, 6000.00, 'BANK_TRANSFER', FALSE, TRUE, 'mock-qr-serra-azul-2026'
WHERE NOT EXISTS (SELECT 1 FROM `StockOrder` WHERE `identifier` = 'MOCK-PO-2026-001' AND `company_id` = @mock_company_id);
SET @mock_stock_order_id := (SELECT `id` FROM `StockOrder` WHERE `identifier` = 'MOCK-PO-2026-001' AND `company_id` = @mock_company_id ORDER BY `id` LIMIT 1);

INSERT INTO `Transaction` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `company_id`, `initiationUserId`, `sourceStockOrder_id`, `semiProduct_id`, `sourceFacility_id`, `isProcessing`, `status`, `inputMeasureUnitType_id`, `inputQuantity`, `outputQuantity`, `pricePerUnit`, `currency`)
SELECT @mock_now, @mock_now, 0, @mock_company_id, @mock_admin_id, @mock_stock_order_id, @mock_semi_product_id, @mock_facility_id, FALSE, 'EXECUTED', @mock_measure_unit_id, 1200.000, 1200.000, 10.00, 'BRL'
WHERE NOT EXISTS (SELECT 1 FROM `Transaction` WHERE `sourceStockOrder_id` = @mock_stock_order_id AND `status` = 'EXECUTED' AND `inputQuantity` = 1200.000);

COMMIT;

-- Quick check after import. The expected result contains non-zero ids for all
-- entities below. Documents are intentionally absent because an uploaded
-- document requires a matching file in the application's file storage.
SELECT
    @mock_admin_id AS mock_admin_user_id,
    @mock_company_id AS mock_company_id,
    @mock_value_chain_id AS mock_value_chain_id,
    @mock_product_id AS mock_product_id,
    @mock_label_id AS mock_label_id,
    @mock_facility_id AS mock_facility_id,
    @mock_farmer_id AS mock_farmer_id,
    @mock_stock_order_id AS mock_stock_order_id;

-- ---------------------------------------------------------------------------
-- Optional relationship-regression scenario
-- ---------------------------------------------------------------------------
-- Enable this block only AFTER applying the migration that removes the old
-- UNIQUE index from Facility.facilityLocation_id. It deliberately assigns the
-- same location to a second facility, exercising the new ManyToOne mapping.
--
-- INSERT INTO `Facility` (`creationTimestamp`, `updateTimestamp`, `entityVersion`, `name`, `isCollectionFacility`, `isPublic`, `isDeactivated`, `company_id`, `facilityType_id`, `facilityLocation_id`)
-- SELECT @mock_now, @mock_now, 0, 'Armazém compartilhado mock', FALSE, TRUE, FALSE, @mock_company_id, @mock_facility_type_id, @mock_facility_location_id
-- WHERE NOT EXISTS (SELECT 1 FROM `Facility` WHERE `company_id` = @mock_company_id AND `name` = 'Armazém compartilhado mock');
