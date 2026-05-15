import os
from flask import Flask, request, jsonify, send_from_directory
from werkzeug.utils import secure_filename

app = Flask(__name__)

# Имя директории для хранения текстовых заметок
STORAGE_DIR = "notes_storage"

# Автоматически создаем папку для заметок, если её ещё нет
if not os.path.exists(STORAGE_DIR):
    os.makedirs(STORAGE_DIR)

# MARK: - 1. Создание и обновление файлов
@app.route('/upload', methods=['POST'])
def upload():
    data = request.json
    if not data or 'filename' not in data or 'text' not in data:
        return jsonify({"error": "Неполные данные в запросе"}), 400
    
    # Очищаем имя файла от вредоносных символов (например, ../)
    safe_name = secure_filename(data['filename'])
    if not safe_name:
        return jsonify({"error": "Недопустимое имя файла"}), 400
        
    file_path = os.path.join(STORAGE_DIR, f"{safe_name}.txt")
    
    # Сохраняем контент в кодировке UTF-8, чтобы не ломался русский текст
    try:
        with open(file_path, "w", encoding="utf-8") as f:
            f.write(data['text'])
        print(f"[POST] Файл успешно сохранен: {safe_name}.txt")
        return jsonify({"status": "success"}), 200
    except Exception as e:
        return jsonify({"error": f"Ошибка записи: {str(e)}"}), 500

# MARK: - 2. Получение списка имен заметок
@app.route('/list', methods=['GET'])
def list_files():
    try:
        # Фильтруем только файлы с расширением .txt и убираем его для отправки в iOS
        files = [f.replace('.txt', '') for f in os.listdir(STORAGE_DIR) if f.endswith('.txt')]
        print(f"[GET] Отдан список файлов. Всего заметок: {len(files)}")
        return jsonify(files), 200
    except Exception as e:
        return jsonify({"error": f"Ошибка чтения директории: {str(e)}"}), 500

# MARK: - 3. Скачивание контента заметки
@app.route('/download', methods=['GET'])
def download():
    filename = request.args.get('file')
    if not filename:
        return jsonify({"error": "Параметр 'file' обязателен"}), 400
    
    # Безопасная проверка имени файла
    safe_name = secure_filename(filename)
    file_path = os.path.join(STORAGE_DIR, safe_name)
    
    if os.path.exists(file_path):
        print(f"[GET] Файл отправлен на устройство: {safe_name}")
        return send_from_directory(STORAGE_DIR, safe_name)
    else:
        return jsonify({"error": "Файл не найден на сервере"}), 404

# MARK: - 4. Удаление заметки
@app.route('/delete', methods=['DELETE'])
def delete_file():
    filename = request.args.get('file')
    if not filename:
        return jsonify({"error": "Параметр 'file' обязателен"}), 400
        
    safe_name = secure_filename(filename)
    file_path = os.path.join(STORAGE_DIR, safe_name)
    
    if os.path.exists(file_path):
        os.remove(file_path)
        print(f"[DELETE] Файл удален с сервера: {safe_name}")
        return jsonify({"status": "deleted"}), 200
    else:
        return jsonify({"error": "Файл не найден"}), 404

# MARK: - Точка запуска
if __name__ == '__main__':
    # host='0.0.0.0' открывает сервер для внешней сети (чтобы зайти с iPhone)
    # port=5000 стандартный порт для Flask
    # debug=True автоматически перезапускает сервер при изменении кода
    app.run(host='0.0.0.0', port=1234, debug=True)
