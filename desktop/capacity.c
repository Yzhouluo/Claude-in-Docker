/* ThunarX status indicator. Only reads block counts, never Windows contents. */
#include <thunarx/thunarx.h>
#include <sys/statvfs.h>
#include <sys/vfs.h>
#include <libintl.h>
#include <string.h>
#include <stdint.h>

static guint64 avail(const char *p) {
    struct statvfs st;
    if(statvfs(p,&st)) return UINT64_MAX;
    return (guint64)st.f_bavail * st.f_frsize;
}
static void update(GtkWidget *w, gpointer unused) {
    if(GTK_IS_STATUSBAR(w)) {
        GtkWidget *box=gtk_statusbar_get_message_area(GTK_STATUSBAR(w));
        GList *items=gtk_container_get_children(GTK_CONTAINER(box));
        for(GList *it=items;it;it=it->next) {
            if(!GTK_IS_LABEL(it->data)) continue;
            GtkLabel *label=GTK_LABEL(it->data);
            const gchar *text=gtk_label_get_text(label);
            const gchar *mark=g_strrstr(text,"Free space: ");
            if(!mark)mark=g_strrstr(text,"可用空间：");
            if(!mark)mark=g_strrstr(text,"可用空间: ");
            if(!mark)mark=g_strrstr(text,"可写约 ");
            if(!mark)continue;
            struct statfs fs;
            if(statfs("/etc/machine-id",&fs) || fs.f_type!=0x01021997)continue;
            guint64 host=avail("/etc/machine-id"),linuxfree=avail("/home/cid");
            if(host==UINT64_MAX || linuxfree==UINT64_MAX)continue;
            double unit=1073741824.0;
            gchar *next=g_strdup_printf("%.*s可写约 %.1f GiB",(int)(mark-text),text,MIN(host,linuxfree)/unit);
            gchar *tip=g_strdup_printf("Windows 可用 %.1f GiB\nLinux 卷可用 %.1f GiB\n按两者较小值估计，共享空间会变化。",host/unit,linuxfree/unit);
            if(strcmp(next,text)!=0)gtk_label_set_text(label,next);
            gtk_widget_set_tooltip_text(GTK_WIDGET(label),tip);
            g_free(tip);g_free(next);
        }
        g_list_free(items);
    } else if(GTK_IS_CONTAINER(w))gtk_container_foreach(GTK_CONTAINER(w),update,NULL);
}
static gboolean tick(gpointer unused) {
    GList *windows=gtk_window_list_toplevels();
    for(GList *it=windows;it;it=it->next)
        if(gtk_widget_get_visible(it->data) && !strcmp(G_OBJECT_TYPE_NAME(it->data),"ThunarWindow"))update(it->data,NULL);
    g_list_free(windows);
    return G_SOURCE_CONTINUE;
}
static guint timer;
G_MODULE_EXPORT void thunar_extension_initialize(ThunarxProviderPlugin *plugin) {
    if(!g_strcmp0(g_getenv("CID_SAME_DRIVE"),"1") && !timer){
        thunarx_provider_plugin_set_resident(plugin,TRUE);
        timer=g_timeout_add(900,tick,NULL);
    }
}
G_MODULE_EXPORT void thunar_extension_shutdown(void) {if(timer){g_source_remove(timer);timer=0;}}
G_MODULE_EXPORT void thunar_extension_list_types(const GType **types,gint *count) {*types=NULL;*count=0;}
