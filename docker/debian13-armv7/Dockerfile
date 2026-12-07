FROM arm32v7/debian:trixie AS base
WORKDIR /opt/pharo

ENV TZ=Europe/Paris

RUN set -eu; \
  ln -snf /usr/share/zoneinfo/$TZ /etc/localtime; \
  echo $TZ > /etc/timezone

RUN apt-get update; \
    apt-get install -q --assume-yes --no-install-recommends \
      ca-certificates \
      build-essential \
      gcc \
      g++ \
      binutils \
      cmake \
      git \
      wget \
      unzip \
      uuid-dev \
      libssl-dev \
      libtool \
      automake \
    ; \
  apt-get clean

RUN mkdir -p /opt/pharo
RUN mkdir -p /opt/pharo/sources
RUN mkdir -p /opt/pharo/build
RUN groupadd --gid 1000 pharo
RUN useradd --uid 501 --gid 1000 --home-dir /opt/pharo --no-create-home --no-user-group pharo
RUN chown 501:1000 /opt/pharo -R && chmod 755 /opt/pharo -R
RUN rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

WORKDIR /opt/pharo
VOLUME  /opt/pharo/sources
VOLUME  /opt/pharo/build
USER pharo
