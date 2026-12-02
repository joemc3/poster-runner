// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'poster_request.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class PosterRequestAdapter extends TypeAdapter<PosterRequest> {
  @override
  final int typeId = 0;

  @override
  PosterRequest read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return PosterRequest(
      uniqueId: fields[0] as String,
      posterNumber: fields[1] as String,
      timestampSent: fields[2] as DateTime,
      timestampPulled: fields[3] as DateTime?,
      status: fields[4] as RequestStatus,
      isSynced: fields[5] as bool,
      releasedToBadge: fields[6] as String?,
      orderId: fields[7] as String?,
      posterTitle: fields[8] as String?,
      source: fields[9] as RequestSource?,
    );
  }

  @override
  void write(BinaryWriter writer, PosterRequest obj) {
    writer
      ..writeByte(10)
      ..writeByte(0)
      ..write(obj.uniqueId)
      ..writeByte(1)
      ..write(obj.posterNumber)
      ..writeByte(2)
      ..write(obj.timestampSent)
      ..writeByte(3)
      ..write(obj.timestampPulled)
      ..writeByte(4)
      ..write(obj.status)
      ..writeByte(5)
      ..write(obj.isSynced)
      ..writeByte(6)
      ..write(obj.releasedToBadge)
      ..writeByte(7)
      ..write(obj.orderId)
      ..writeByte(8)
      ..write(obj.posterTitle)
      ..writeByte(9)
      ..write(obj.source);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PosterRequestAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class RequestStatusAdapter extends TypeAdapter<RequestStatus> {
  @override
  final int typeId = 1;

  @override
  RequestStatus read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return RequestStatus.sent;
      case 1:
        return RequestStatus.pending;
      case 2:
        return RequestStatus.fulfilled;
      default:
        return RequestStatus.sent;
    }
  }

  @override
  void write(BinaryWriter writer, RequestStatus obj) {
    switch (obj) {
      case RequestStatus.sent:
        writer.writeByte(0);
        break;
      case RequestStatus.pending:
        writer.writeByte(1);
        break;
      case RequestStatus.fulfilled:
        writer.writeByte(2);
        break;
    }
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RequestStatusAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}

class RequestSourceAdapter extends TypeAdapter<RequestSource> {
  @override
  final int typeId = 4;

  @override
  RequestSource read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return RequestSource.frontDesk;
      case 1:
        return RequestSource.scan;
      default:
        return RequestSource.frontDesk;
    }
  }

  @override
  void write(BinaryWriter writer, RequestSource obj) {
    switch (obj) {
      case RequestSource.frontDesk:
        writer.writeByte(0);
        break;
      case RequestSource.scan:
        writer.writeByte(1);
        break;
    }
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RequestSourceAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
