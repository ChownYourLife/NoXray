// Xray duplicates fd on success. The caller still owns the original descriptor.
int NXStart(const char *config, const char *assets, int fd);
void NXStop(void);
