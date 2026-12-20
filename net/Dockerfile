FROM ghcr.io/sagernet/sing-box@sha256:b9ae4fd0fc4fee5ee15d660ee6f7d9d1fa9865a18ce6012377e62e39482ce3fa
COPY --chmod=0755 start egress-ready /usr/local/bin/
COPY filter.nft /etc/cid/filter.nft
ENTRYPOINT ["/usr/local/bin/start"]
CMD []
LABEL io.cid.host-socks="1"
