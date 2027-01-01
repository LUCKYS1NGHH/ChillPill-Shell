#include "AppStats.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSaveFile>
#include <QtConcurrentRun>

namespace {

QString usagePath()
{
    return QDir::homePath() + "/.cache/chillpill-shell/app-usage.json";
}

// counts the program of every command on one history line
void countLine(const QString &line, bool skipFirst, QHash<QString, int> &counts)
{
    static const QRegularExpression separators("[;|&()]+");
    static const QRegularExpression blanks("\\s+");
    static const QRegularExpression assignment("^[A-Za-z_][A-Za-z0-9_]*=");
    static const QSet<QString> wrappers = {
        "sudo", "doas", "nohup", "setsid", "exec", "env", "command", "time",
        "then", "do", "else", "elif", "if", "while", "until", "!", "{"};

    const QStringList segments = line.split(separators);
    for (int s = skipFirst ? 1 : 0; s < segments.size(); ++s) {
        const QStringList words = segments[s].split(blanks, Qt::SkipEmptyParts);
        int i = 0;
        while (i < words.size() && (wrappers.contains(words[i]) || assignment.match(words[i]).hasMatch()))
            ++i;
        if (i >= words.size())
            continue;

        QString program = words[i].section('/', -1);
        if (program == "flatpak" && words.value(i + 1) == "run") {
            int j = i + 2;
            while (j < words.size() && words[j].startsWith('-'))
                ++j;
            program = "flatpak:" + words.value(j);
        }
        ++counts[program];
    }
}

AppStats::Scan scan(const QString &oldStamp)
{
    static const QRegularExpression zshPrefix("^: \\d+:\\d+;");
    const QString home = QDir::homePath();
    const QStringList files = {home + "/.bash_history", home + "/.zsh_history",
                               home + "/.local/share/fish/fish_history"};
    AppStats::Scan result;

    const QStringList desktops = QDir(home + "/.local/share/applications")
                                     .entryList({"*.desktop"}, QDir::Files);
    for (const QString &name : desktops)
        result.userApps.insert(name.chopped(8), true);

    for (const QString &path : files) {
        const QFileInfo info(path);
        result.stamp += QString("%1:%2;").arg(info.size())
                            .arg(info.lastModified().toMSecsSinceEpoch());
    }
    if (result.stamp == oldStamp)
        return result;

    QHash<QString, int> counts;
    for (int f = 0; f < files.size(); ++f) {
        QFile file(files[f]);
        if (!file.open(QIODevice::ReadOnly))
            continue;

        const bool bash = f == 0;
        const bool fish = f == 2;
        bool continued = false;
        while (!file.atEnd()) {
            QString line = QString::fromUtf8(file.readLine());
            while (line.endsWith('\n'))
                line.chop(1);

            if (line.startsWith('#') || line.startsWith("    - ")
                || line.startsWith("  when:") || line.startsWith("  paths:"))
                continue;

            line.remove(zshPrefix);
            if (fish && line.startsWith("- cmd: ")) {
                line.remove(0, 7);
                line.replace("\\n", ";");
            }

            const bool skipFirst = continued;
            continued = bash && line.endsWith('\\');
            if (line.endsWith('\\'))
                line.chop(1);
            countLine(line, skipFirst, counts);
        }
    }

    for (auto it = counts.cbegin(); it != counts.cend(); ++it)
        result.shellUsage.insert(it.key(), it.value());
    result.parsed = true;
    return result;
}

} // namespace

AppStats::AppStats(QObject *parent) : QObject(parent)
{
    connect(&m_watcher, &QFutureWatcher<Scan>::finished, this, &AppStats::apply);
    loadUsage();
}

AppStats::~AppStats()
{
    m_watcher.waitForFinished();
}

void AppStats::refresh()
{
    if (!m_watcher.isRunning())
        m_watcher.setFuture(QtConcurrent::run(scan, m_stamp));
}

void AppStats::apply()
{
    const Scan result = m_watcher.result();
    if (result.parsed) {
        m_stamp = result.stamp;
        if (m_shellUsage != result.shellUsage) {
            m_shellUsage = result.shellUsage;
            emit shellUsageChanged();
        }
    }
    if (m_userApps != result.userApps) {
        m_userApps = result.userApps;
        emit userAppsChanged();
    }
}

void AppStats::recordLaunch(const QString &id, const QString &dayPart)
{
    if (id.isEmpty())
        return;

    const QString slot = dayPart + ":" + id;
    m_usage[id] = m_usage.value(id).toInt() + 1;
    m_usage[slot] = m_usage.value(slot).toInt() + 1;
    m_usage["last:" + id] = QDateTime::currentMSecsSinceEpoch();
    saveUsage();
    emit usageChanged();
}

void AppStats::loadUsage()
{
    QFile file(usagePath());
    if (file.open(QIODevice::ReadOnly))
        m_usage = QJsonDocument::fromJson(file.readAll()).object().toVariantMap();
}

void AppStats::saveUsage() const
{
    QDir().mkpath(QFileInfo(usagePath()).absolutePath());
    QSaveFile file(usagePath());
    if (!file.open(QIODevice::WriteOnly))
        return;
    file.write(QJsonDocument(QJsonObject::fromVariantMap(m_usage)).toJson(QJsonDocument::Compact));
    if (!file.commit())
        qWarning("AppStats: could not save app usage");
}
