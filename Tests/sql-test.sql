-- Veritabanı testlerinin (SQLTests.swift) beklediği kullanıcılar ve örnek veri. Yalnızca deneme sunucusunda çalıştır:
--   mysql -h 127.0.0.1 -P <port> -u root < Tests/sql-test.sql
--   WOX_MYSQL=<port> ./build.sh test
-- Şifresiz `root` da gerekir (mysqld --initialize-insecure ile kurulan boş bir veri klasörü yeter).
SET NAMES utf8mb4;
CREATE USER IF NOT EXISTS 'wox'@'%' IDENTIFIED WITH caching_sha2_password BY 'gizli şifre';
CREATE USER IF NOT EXISTS 'eski'@'%' IDENTIFIED WITH sha256_password BY 'abc123';
GRANT ALL ON *.* TO 'wox'@'%', 'eski'@'%';

DROP DATABASE IF EXISTS dukkan;
CREATE DATABASE dukkan CHARACTER SET utf8mb4;
USE dukkan;
CREATE TABLE musteriler (id INT UNSIGNED AUTO_INCREMENT PRIMARY KEY, ad VARCHAR(80) NOT NULL, eposta VARCHAR(120) NULL UNIQUE, sehir VARCHAR(40), bakiye DECIMAL(10,2) NOT NULL DEFAULT 0, aktif TINYINT(1) NOT NULL DEFAULT 1, notlar TEXT, ayar JSON, foto BLOB, kayit DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP, bayrak BIT(3) DEFAULT b'101') COMMENT='Müşteriler';
CREATE TABLE siparisler (id BIGINT AUTO_INCREMENT PRIMARY KEY, musteri_id INT UNSIGNED NOT NULL, tutar DECIMAL(10,2) NOT NULL, durum ENUM('yeni','hazir','kargoda','teslim') NOT NULL DEFAULT 'yeni', tarih DATE, KEY (musteri_id), CONSTRAINT fk_musteri FOREIGN KEY (musteri_id) REFERENCES musteriler(id) ON DELETE CASCADE);
CREATE TABLE gunluk (zaman DATETIME, mesaj VARCHAR(200), seviye INT);
CREATE VIEW aktif_musteriler AS SELECT id, ad, sehir FROM musteriler WHERE aktif = 1;
SET SESSION cte_max_recursion_depth = 100000;
INSERT INTO musteriler (ad, eposta, sehir, bakiye, aktif, notlar, ayar, foto)
WITH RECURSIVE n AS (SELECT 1 i UNION ALL SELECT i+1 FROM n WHERE i < 5200)
SELECT CONCAT(ELT(1 + i % 8, 'Ayşe','Mehmet','Zeynep','Ömer','Elif','Çağrı','İpek','Şule'), ' ', ELT(1 + (i DIV 8) % 6, 'Yılmaz','Kaya','Demir','Çelik','Öztürk','Şahin')),
 IF(i % 17 = 0, NULL, CONCAT('kisi', i, '@ornek.com')), ELT(1 + i % 5, 'İstanbul','Ankara','İzmir','Bursa', NULL), ROUND(RAND(i) * 5000, 2), i % 7 <> 0,
 IF(i % 11 = 0, CONCAT('Satır 1\nSatır 2 — "tırnak" ve ''tek'' ; noktalı virgül, ', i), NULL), IF(i % 9 = 0, JSON_OBJECT('dil', 'tr', 'puan', i), NULL), IF(i % 50 = 0, UNHEX(SHA2(i, 256)), NULL) FROM n;
INSERT INTO siparisler (musteri_id, tutar, durum, tarih)
WITH RECURSIVE n AS (SELECT 1 i UNION ALL SELECT i+1 FROM n WHERE i < 20000)
SELECT 1 + i % 5200, ROUND(RAND(i) * 900 + 10, 2), ELT(1 + i % 4, 'yeni','hazir','kargoda','teslim'), DATE_ADD('2026-01-01', INTERVAL i % 365 DAY) FROM n;
INSERT INTO gunluk VALUES (NOW(), 'ilk', 1), (NOW(), 'ikinci', 2), (NULL, NULL, NULL), (NOW(), 'ikinci', 2);
