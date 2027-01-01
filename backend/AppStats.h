#pragma once

#include <QFutureWatcher>
#include <QObject>
#include <QSet>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

// App launch statistics for Spotlight: the usage cache, shell history counts
// and the list of user-installed .desktop files.
class AppStats : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QVariantMap usage READ usage NOTIFY usageChanged)
    Q_PROPERTY(QVariantMap shellUsage READ shellUsage NOTIFY shellUsageChanged)
    Q_PROPERTY(QVariantMap userApps READ userApps NOTIFY userAppsChanged)

public:
    struct Scan {
        QString stamp;          // size + mtime of the history files
        bool parsed = false;    // false if the history did not change
        QVariantMap shellUsage;
        QVariantMap userApps;
    };

    explicit AppStats(QObject *parent = nullptr);
    ~AppStats() override;

    QVariantMap usage() const { return m_usage; }
    QVariantMap shellUsage() const { return m_shellUsage; }
    QVariantMap userApps() const { return m_userApps; }

    Q_INVOKABLE void refresh();   // scans in a worker thread
    Q_INVOKABLE void recordLaunch(const QString &id, const QString &dayPart);

signals:
    void usageChanged();
    void shellUsageChanged();
    void userAppsChanged();

private:
    void loadUsage();
    void saveUsage() const;
    void apply();

    QVariantMap m_usage;
    QVariantMap m_shellUsage;
    QVariantMap m_userApps;
    QString m_stamp;
    QFutureWatcher<Scan> m_watcher;
};
