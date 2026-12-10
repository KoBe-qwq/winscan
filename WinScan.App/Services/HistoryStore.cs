using System;
using System.Collections.Generic;
using System.IO;
using System.Threading.Tasks;
using Microsoft.Data.Sqlite;
using WinScan.Models;

namespace WinScan.Services;

/// <summary>
/// 扫描历史的 SQLite 持久化层。
/// 数据库文件固定放在 LocalApplicationData\WinScan\winscan.db，避免污染安装目录（exe 目录可能只读）。
/// 全 async：每个操作在后台线程打开连接、执行、关闭，不阻塞 UI 线程。
/// </summary>
public class HistoryStore
{
    private static string DbDir => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "WinScan");

    private static string DbPath => Path.Combine(DbDir, "winscan.db");

    private static string ConnString => $"Data Source={DbPath}";

    /// <summary>建库建表（首次运行时调用）。</summary>
    public async Task InitAsync()
    {
        try { Directory.CreateDirectory(DbDir); } catch { /* ignore */ }

        await using var db = await OpenAsync().ConfigureAwait(false);
        await using var cmd = db.CreateCommand();
        cmd.CommandText = @"
CREATE TABLE IF NOT EXISTS scans (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    scanned_at   TEXT    NOT NULL,
    hostname     TEXT    NOT NULL DEFAULT '',
    mode         TEXT    NOT NULL DEFAULT '',
    is_admin     INTEGER NOT NULL DEFAULT 0,
    redact       INTEGER NOT NULL DEFAULT 0,
    report_dir    TEXT    NOT NULL DEFAULT '',
    sec          REAL    NOT NULL DEFAULT 0,
    errors       INTEGER NOT NULL DEFAULT 0,
    warnings     INTEGER NOT NULL DEFAULT 0,
    ok           INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS ix_scans_scanned_at ON scans(scanned_at DESC);
CREATE INDEX IF NOT EXISTS ix_scans_hostname  ON scans(hostname);";
        await cmd.ExecuteNonQueryAsync().ConfigureAwait(false);
    }

    private static async Task<SqliteConnection> OpenAsync()
    {
        var db = new SqliteConnection(ConnString);
        await db.OpenAsync().ConfigureAwait(false);
        return db;
    }

    /// <summary>插入一条扫描记录，返回新行 id。</summary>
    public async Task<long> InsertAsync(HistoryRecord r)
    {
        await using var db = await OpenAsync().ConfigureAwait(false);
        await using var cmd = db.CreateCommand();
        cmd.CommandText = @"
INSERT INTO scans (scanned_at, hostname, mode, is_admin, redact, report_dir, sec, errors, warnings, ok)
VALUES ($a,$b,$c,$d,$e,$f,$g,$h,$i,$j);
SELECT last_insert_rowid();";
        cmd.Parameters.AddWithValue("$a", r.ScannedAt.ToString("o"));
        cmd.Parameters.AddWithValue("$b", r.Hostname);
        cmd.Parameters.AddWithValue("$c", r.Mode);
        cmd.Parameters.AddWithValue("$d", r.IsAdmin ? 1 : 0);
        cmd.Parameters.AddWithValue("$e", r.Redact ? 1 : 0);
        cmd.Parameters.AddWithValue("$f", r.ReportDir);
        cmd.Parameters.AddWithValue("$g", r.Sec);
        cmd.Parameters.AddWithValue("$h", r.Errors);
        cmd.Parameters.AddWithValue("$i", r.Warnings);
        cmd.Parameters.AddWithValue("$j", r.Ok ? 1 : 0);
        var id = (long)(await cmd.ExecuteScalarAsync().ConfigureAwait(false))!;
        r.Id = id;
        return id;
    }

    /// <summary>按关键词搜索（主机名 / 目录模糊匹配），默认按时间倒序。keyword 为空返回全部。</summary>
    public async Task<List<HistoryRecord>> SearchAsync(string? keyword)
    {
        var list = new List<HistoryRecord>();
        await using var db = await OpenAsync().ConfigureAwait(false);
        await using var cmd = db.CreateCommand();
        if (string.IsNullOrWhiteSpace(keyword))
        {
            cmd.CommandText = "SELECT * FROM scans ORDER BY scanned_at DESC LIMIT 500;";
        }
        else
        {
            var k = $"%{keyword.Trim()}%";
            cmd.CommandText = @"SELECT * FROM scans
WHERE hostname LIKE $k OR report_dir LIKE $k OR mode LIKE $k
ORDER BY scanned_at DESC LIMIT 500;";
            cmd.Parameters.AddWithValue("$k", k);
        }

        await using var rd = await cmd.ExecuteReaderAsync().ConfigureAwait(false);
        while (await rd.ReadAsync().ConfigureAwait(false))
        {
            var rec = new HistoryRecord
            {
                Id = rd.GetInt64(rd.GetOrdinal("id")),
                ScannedAt = ParseTime(rd.GetString(rd.GetOrdinal("scanned_at"))),
                Hostname = rd.GetString(rd.GetOrdinal("hostname")),
                Mode = rd.GetString(rd.GetOrdinal("mode")),
                IsAdmin = rd.GetInt32(rd.GetOrdinal("is_admin")) != 0,
                Redact = rd.GetInt32(rd.GetOrdinal("redact")) != 0,
                ReportDir = rd.GetString(rd.GetOrdinal("report_dir")),
                Sec = rd.GetDouble(rd.GetOrdinal("sec")),
                Errors = rd.GetInt32(rd.GetOrdinal("errors")),
                Warnings = rd.GetInt32(rd.GetOrdinal("warnings")),
                Ok = rd.GetInt32(rd.GetOrdinal("ok")) != 0,
            };
            rec.DirExists = Directory.Exists(rec.ReportDir);
            list.Add(rec);
        }
        return list;
    }

    /// <summary>按 id 删除记录（不删报告文件，仅删数据库行）。</summary>
    public async Task DeleteAsync(long id)
    {
        await using var db = await OpenAsync().ConfigureAwait(false);
        await using var cmd = db.CreateCommand();
        cmd.CommandText = "DELETE FROM scans WHERE id = $id;";
        cmd.Parameters.AddWithValue("$id", id);
        await cmd.ExecuteNonQueryAsync().ConfigureAwait(false);
    }

    /// <summary>清空全部历史（不动报告文件）。</summary>
    public async Task ClearAsync()
    {
        await using var db = await OpenAsync().ConfigureAwait(false);
        await using var cmd = db.CreateCommand();
        cmd.CommandText = "DELETE FROM scans;";
        await cmd.ExecuteNonQueryAsync().ConfigureAwait(false);
    }

    /// <summary>返回记录总数（用于设置页展示）。</summary>
    public async Task<int> CountAsync()
    {
        await using var db = await OpenAsync().ConfigureAwait(false);
        await using var cmd = db.CreateCommand();
        cmd.CommandText = "SELECT COUNT(*) FROM scans;";
        var v = await cmd.ExecuteScalarAsync().ConfigureAwait(false);
        return v is long l ? (int)l : 0;
    }

    private static DateTime ParseTime(string s)
        => DateTime.TryParse(s, null, System.Globalization.DateTimeStyles.RoundtripKind, out var t)
            ? t.ToLocalTime() : DateTime.Now;
}
